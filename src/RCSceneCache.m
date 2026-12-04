#import "RCSceneCache.h"
#import "RooftopCatsOptions.h"
#import <CommonCrypto/CommonDigest.h>
#import <compression.h>
#import <zlib.h>
#import <stdatomic.h>

static NSString *digest(NSData *data) {
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,bytes);
    NSMutableString *s=[NSMutableString string];
    for(NSUInteger i=0;i<sizeof(bytes);i++)[s appendFormat:@"%02x",bytes[i]];
    return s;
}

// The decoded cache is shared by every scene in this process (gallery thumbnail, preview, each display):
// it is decoded once, in the background, from the moment the screensaver loads, with the phases decoded
// and checked in parallel. It is released a couple of minutes after the last scene that used it.
static NSString *const kPhases[]={@"world",@"clouds",@"backdrop",@"trees"};
static const NSUInteger kPhaseCount=4;
static NSObject *gCacheLock;
static dispatch_group_t gCacheGroup;
static BOOL gCacheStarted;
static NSDictionary *gCacheIndex;                    // manifest, when it matched the scene and every phase decoded
static NSDictionary<NSString *,NSData *> *gCacheData;
static NSDictionary<NSString *,NSString *> *gCacheMeta;
static NSString *gCacheHTMLHash;
static NSUInteger gCacheUse;

// Reads one cache folder: its manifest must be for this very scene file, and every phase must decode and check out.
static BOOL RCReadCache(NSURL *folder, NSString *htmlHash, NSDictionary **indexOut, NSDictionary **dataOut, NSDictionary **metaOut) {
    NSData *indexData=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"manifest.json"]];
    NSDictionary *index=indexData?[NSJSONSerialization JSONObjectWithData:indexData options:0 error:NULL]:nil;
    if(!htmlHash||![index isKindOfClass:NSDictionary.class]||[index[@"format"] integerValue]!=3||![index[@"codec"] isEqual:@"lz4"]||![index[@"htmlSHA256"] isEqual:htmlHash])return NO;
    NSMutableDictionary *found=[NSMutableDictionary dictionary],*foundMeta=[NSMutableDictionary dictionary];
    dispatch_apply(kPhaseCount,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^(size_t n){@autoreleasepool{
        NSString *phase=kPhases[n];NSDictionary *spec=index[@"phases"][phase];
        NSUInteger size=[spec[@"bytes"] unsignedIntegerValue];
        if(!size||size>768*1024*1024)return;
        NSData *compressed=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:[phase stringByAppendingString:@".bin.lz4"]] options:NSDataReadingMappedIfSafe error:NULL];
        NSMutableData *bytes=[NSMutableData dataWithLength:size];
        size_t length=compressed?compression_decode_buffer(bytes.mutableBytes,size,compressed.bytes,compressed.length,NULL,COMPRESSION_LZ4):0;
        // The bundle's code signature covers its own cache. CRC catches
        // incomplete/corrupt cache reads cheaply; SHA-256 remains in the build
        // manifest for exact archive verification without a startup-wide hash.
        if(length!=size||!spec[@"crc32"]||crc32_z(0,bytes.bytes,bytes.length)!=[spec[@"crc32"] unsignedLongValue])return;
        NSUInteger metaLength=[spec[@"metadataBytes"] unsignedIntegerValue];
        if(metaLength>size)return;
        for(NSDictionary *entry in [spec[@"buffers"] allValues]){
            NSUInteger offset=[entry[@"offset"] unsignedIntegerValue],count=[entry[@"bytes"] unsignedIntegerValue];
            if(offset>size||count>size-offset)return;
        }
        NSString *meta=[[NSString alloc] initWithBytes:bytes.bytes length:metaLength encoding:NSUTF8StringEncoding];
        if(!meta)return;
        @synchronized(found){found[phase]=bytes;foundMeta[phase]=meta;}
    }});
    if(found.count!=kPhaseCount)return NO;                 // any phase missing or corrupt: no cache, full procedural build
    *indexOut=index;*dataOut=[found copy];*metaOut=[foundMeta copy];return YES;
}
static void RCLoadSharedCache(NSURL *htmlURL) {
    NSString *html=[NSString stringWithContentsOfURL:htmlURL encoding:NSUTF8StringEncoding error:NULL];
    NSString *htmlHash=html?digest([html dataUsingEncoding:NSUTF8StringEncoding]):nil;
    NSURL *folder=[[htmlURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"startup-cache"];
    NSDictionary *index=nil,*data=nil,*meta=nil;
    if(!RCReadCache(folder,htmlHash,&index,&data,&meta))return;
    @synchronized(gCacheLock){gCacheData=data;gCacheMeta=meta;gCacheHTMLHash=htmlHash;gCacheIndex=index;}
}

// What a cache is good for: everything the baked surfaces depend on. The scene builds the same string (tvBakeKey).
static NSString *RCSceneKey(JSContext *context) {
    JSValue *o=context[@"window"][@"rooftopCatsOptions"];
    NSInteger scale=[context[@"window"][@"rooftopCatsRenderScale"] toInt32];if(scale<1||scale>5)scale=3;
    NSString *season=[o[@"season"] toString];
    if(![@[@"spring",@"summer",@"autumn",@"winter"] containsObject:season]){
        NSInteger m=[NSCalendar.currentCalendar component:NSCalendarUnitMonth fromDate:NSDate.date]-1;
        if([[o[@"hemisphere"] toString] isEqual:@"south"])m=(m+6)%12;
        season=m<2||m==11?@"winter":m<5?@"spring":m<8?@"summer":@"autumn";
    }
    return [NSString stringWithFormat:@"%ld|%@|%@|%@|%@",(long)scale,[o[@"world"] toString],[o[@"art"] toString],[[o[@"experience"] toString] isEqual:@"lanterns"]?@"true":@"false",season];
}
// Caches this Mac saved itself, for looks the bundle has none for (another resolution, world, art style or season).
static NSURL *RCSavedCacheRoot(void) { return [RCDataDirectory() URLByAppendingPathComponent:@"startup-cache"]; }
static NSURL *RCSavedCacheFolder(NSString *key, NSString *htmlHash) {
    NSString *name=[digest([[NSString stringWithFormat:@"%@|%@",key,htmlHash] dataUsingEncoding:NSUTF8StringEncoding]) substringToIndex:16];
    return [RCSavedCacheRoot() URLByAppendingPathComponent:name];
}
// Keep the four most recently used; drop older ones and anything a crashed save left behind.
static void RCPruneSavedCaches(void) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSArray<NSURL *> *all=[fm contentsOfDirectoryAtURL:RCSavedCacheRoot() includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:NULL];
    NSMutableArray<NSURL *> *kept=[NSMutableArray array];
    for(NSURL *url in all){
        NSDate *date=nil;[url getResourceValue:&date forKey:NSURLContentModificationDateKey error:NULL];
        if([url.lastPathComponent hasPrefix:@".saving-"]){if(!date||-date.timeIntervalSinceNow>3600)[fm removeItemAtURL:url error:NULL];}
        else [kept addObject:url];
    }
    [kept sortUsingComparator:^NSComparisonResult(NSURL *a,NSURL *b){NSDate *da=nil,*db=nil;[a getResourceValue:&da forKey:NSURLContentModificationDateKey error:NULL];[b getResourceValue:&db forKey:NSURLContentModificationDateKey error:NULL];return [db?:NSDate.distantPast compare:da?:NSDate.distantPast];}];
    for(NSUInteger i=4;i<kept.count;i++)[fm removeItemAtURL:kept[i] error:NULL];
}

void RCPrepareSceneCache(NSURL *htmlURL) {
    static dispatch_once_t once;dispatch_once(&once,^{gCacheLock=[NSObject new];});
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    if(!htmlURL||[env[@"ROOFTOPCATS_BAKE_DIR"] length]||env[@"ROOFTOPCATS_DISABLE_BAKE"])return;
    @synchronized(gCacheLock){
        if(gCacheStarted)return;
        gCacheStarted=YES;gCacheGroup=dispatch_group_create();
        dispatch_group_async(gCacheGroup,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{@autoreleasepool{RCLoadSharedCache(htmlURL);}});
    }
}

static void RCReleaseSharedCacheLater(void) {
    NSUInteger use;@synchronized(gCacheLock){use=++gCacheUse;}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(120*NSEC_PER_SEC)),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        @synchronized(gCacheLock){if(gCacheUse!=use)return;gCacheData=nil;gCacheMeta=nil;gCacheIndex=nil;gCacheStarted=NO;}
    });
}

void RCInstallSceneCache(JSContext *context, NSURL *htmlURL, NSString *html) {
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSString *capture=env[@"ROOFTOPCATS_BAKE_DIR"];
        NSString *htmlHash=digest([html dataUsingEncoding:NSUTF8StringEncoding]);
    NSDictionary *index=nil;NSMutableDictionary *loaded=[NSMutableDictionary dictionary],*metadata=[NSMutableDictionary dictionary];
    NSString *key=RCSceneKey(context);
    NSString *recordTo=capture.length?capture:nil;NSURL *saveAs=nil;       // where a new cache is written, and the folder it becomes once complete
    BOOL valid=NO;
    if(!capture.length&&!env[@"ROOFTOPCATS_DISABLE_BAKE"]){
        NSURL *bundled=[[htmlURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"startup-cache/manifest.json"];
        NSData *bundledData=[NSData dataWithContentsOfURL:bundled];
        NSDictionary *bundledIndex=bundledData?[NSJSONSerialization JSONObjectWithData:bundledData options:0 error:NULL]:nil;
        if([bundledIndex isKindOfClass:NSDictionary.class]&&[bundledIndex[@"key"] isEqual:key]){   // the look the bundle ships a cache for
            RCPrepareSceneCache(htmlURL);
            dispatch_group_t group=nil;@synchronized(gCacheLock){group=gCacheGroup;}
            if(group)dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
            @synchronized(gCacheLock){
                if(gCacheData&&[gCacheHTMLHash isEqual:htmlHash]&&[gCacheIndex[@"key"] isEqual:key]){index=gCacheIndex;[loaded addEntriesFromDictionary:gCacheData];[metadata addEntriesFromDictionary:gCacheMeta];}
            }
            if(index)RCReleaseSharedCacheLater();
        }
        if(!index){                                                         // the bundle's cache for a finer render scale
            NSURL *folder=[[htmlURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:[NSString stringWithFormat:@"startup-cache-%d",[context[@"window"][@"rooftopCatsRenderScale"] toInt32]]];
            NSDictionary *i=nil,*d=nil,*m=nil;
            if(RCReadCache(folder,htmlHash,&i,&d,&m)&&[i[@"key"] isEqual:key]){index=i;[loaded addEntriesFromDictionary:d];[metadata addEntriesFromDictionary:m];}
        }
        if(!index){                                                         // one this Mac saved after an earlier start
            NSURL *folder=RCSavedCacheFolder(key,htmlHash);NSDictionary *i=nil,*d=nil,*m=nil;
            if(RCReadCache(folder,htmlHash,&i,&d,&m)&&[i[@"key"] isEqual:key]){
                index=i;[loaded addEntriesFromDictionary:d];[metadata addEntriesFromDictionary:m];
                [folder setResourceValue:NSDate.date forKey:NSURLContentModificationDateKey error:NULL];   // most recently used
            }else if(!env[@"ROOFTOPCATS_NO_CACHE_SAVE"]){                   // none yet: save one while this scene builds itself
                static _Atomic unsigned saves;
                [NSFileManager.defaultManager removeItemAtURL:folder error:NULL];   // an unreadable leftover would block the new one
                saveAs=folder;
                recordTo=[RCSavedCacheRoot() URLByAppendingPathComponent:[NSString stringWithFormat:@".saving-%d-%u-%@",getpid(),++saves,folder.lastPathComponent]].path;
                [NSFileManager.defaultManager removeItemAtPath:recordTo error:NULL];
            }
        }
        valid=index!=nil;
    }
    if(!index&&capture.length){            // baking: the record below still needs the manifest of the cache being written
        NSURL *folder=[[htmlURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"startup-cache"];
        NSData *indexData=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"manifest.json"]];
        index=indexData?[NSJSONSerialization JSONObjectWithData:indexData options:0 error:NULL]:nil;
    }
    context[@"nativeBakeRecording"]=[JSValue valueWithBool:recordTo.length>0 inContext:context];
    if(valid)context[@"nativeBakedKey"]=index[@"key"];
    else {[loaded removeAllObjects];[metadata removeAllObjects];}
    NSMutableDictionary *record=[@{@"format":@3,@"codec":@"lz4",@"htmlSHA256":htmlHash,@"key":key,@"phases":[NSMutableDictionary dictionary]} mutableCopy];
    __weak JSContext *weakContext=context;
    context[@"nativeBakedMetadata"]=^id(NSString *phase){return metadata[phase]?:NSNull.null;};
    context[@"nativeBakedCheckpoint"]=^id(NSString *phase,JSValue *buffers,JSValue *meta){
        JSContext *ctx=weakContext;
        NSArray *keys=[[ctx evaluateScript:@"Object.keys"] callWithArguments:@[buffers]].toArray;
        NSData *existing=loaded[phase];NSDictionary *spec=index[@"phases"][phase];
        if(existing){
            if(keys.count!=[spec[@"buffers"] count]){ctx.exception=[JSValue valueWithNewErrorFromMessage:@"Baked surface count mismatch" inContext:ctx];return NSNull.null;}
            // Validate every destination before copying any surface.
            for(NSString *key in keys){
                JSValueRef exception=NULL;JSObjectRef array=JSValueToObject(ctx.JSGlobalContextRef,buffers[key].JSValueRef,&exception);
                size_t n=array?JSObjectGetTypedArrayByteLength(ctx.JSGlobalContextRef,array,&exception):0;
                if(exception||!spec[@"buffers"][key]||n!=[spec[@"buffers"][key][@"bytes"] unsignedLongLongValue]){ctx.exception=[JSValue valueWithNewErrorFromMessage:@"Baked surface size mismatch" inContext:ctx];return NSNull.null;}
            }
            for(NSString *key in keys){
                JSObjectRef array=JSValueToObject(ctx.JSGlobalContextRef,buffers[key].JSValueRef,NULL);
                void *target=JSObjectGetTypedArrayBytesPtr(ctx.JSGlobalContextRef,array,NULL);
                NSDictionary *entry=spec[@"buffers"][key];
                memcpy(target,(const char *)existing.bytes+[entry[@"offset"] unsignedIntegerValue],[entry[@"bytes"] unsignedIntegerValue]);
            }
            id result=metadata[phase];
            [loaded removeObjectForKey:phase];[metadata removeObjectForKey:phase];
            return result;
        }
        if(!recordTo.length)return NSNull.null;
        NSString *jsonText=[[ctx evaluateScript:@"JSON.stringify"] callWithArguments:@[meta]].toString;
        NSData *json=[jsonText dataUsingEncoding:NSUTF8StringEncoding];
        if(!json){ctx.exception=[JSValue valueWithNewErrorFromMessage:@"Cannot serialize baked metadata" inContext:ctx];return NSNull.null;}
        NSMutableData *bytes=[json mutableCopy];NSMutableDictionary *entries=[NSMutableDictionary dictionary];
        for(NSString *key in keys){
            JSObjectRef array=JSValueToObject(ctx.JSGlobalContextRef,buffers[key].JSValueRef,NULL);
            size_t n=JSObjectGetTypedArrayByteLength(ctx.JSGlobalContextRef,array,NULL);
            const void *source=JSObjectGetTypedArrayBytesPtr(ctx.JSGlobalContextRef,array,NULL);
            entries[key]=@{@"offset":@(bytes.length),@"bytes":@(n)};[bytes appendBytes:source length:n];
        }
        NSMutableData *compressed=[NSMutableData dataWithLength:bytes.length+bytes.length/255+65536];
        size_t length=compression_encode_buffer(compressed.mutableBytes,compressed.length,bytes.bytes,bytes.length,NULL,COMPRESSION_LZ4);
        if(!length){ctx.exception=[JSValue valueWithNewErrorFromMessage:@"Cannot compress baked surfaces" inContext:ctx];return NSNull.null;}
        compressed.length=length;
        [NSFileManager.defaultManager createDirectoryAtPath:recordTo withIntermediateDirectories:YES attributes:nil error:NULL];
        [compressed writeToFile:[recordTo stringByAppendingPathComponent:[phase stringByAppendingString:@".bin.lz4"]] atomically:YES];
        record[@"phases"][phase]=@{@"bytes":@(bytes.length),@"metadataBytes":@(json.length),@"buffers":entries,@"sha256":digest(bytes),@"crc32":@(crc32(0,bytes.bytes,(uInt)bytes.length))};
        [[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingPrettyPrinted error:NULL] writeToFile:[recordTo stringByAppendingPathComponent:@"manifest.json"] atomically:YES];
        if(saveAs&&[record[@"phases"] count]==kPhaseCount){                // complete: it becomes this look's cache, unless another copy of the scene got there first
            NSFileManager *fm=NSFileManager.defaultManager;
            if(![fm moveItemAtPath:recordTo toPath:saveAs.path error:NULL])[fm removeItemAtPath:recordTo error:NULL];
            RCPruneSavedCaches();
        }
        return NSNull.null;
    };
}
