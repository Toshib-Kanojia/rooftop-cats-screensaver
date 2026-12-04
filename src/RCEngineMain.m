// RooftopCatsEngine: runs the scene for the screensaver in a process of its own, where JavaScriptCore may use its
// JIT (the screensaver host is not allowed to), so the scene's JavaScript runs many times faster.
// It is started by the screensaver with its options on stdin, renders on its own clock, writes each finished frame
// into a shared ring of frames, and prints one JSON line per message on stdout. It quits when stdin closes.
#import <Foundation/Foundation.h>
#import <sys/mman.h>
#import <malloc/malloc.h>
#import <pthread/qos.h>
#import "RooftopCatsRenderer.h"
#import "RooftopCatsOptions.h"
#import "RCMetalScene.h"

static void reply(NSDictionary *message) {                       // one JSON line to the screensaver
    NSData *data=[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL];if(!data)return;
    @synchronized(NSFileHandle.class){fwrite(data.bytes,1,data.length,stdout);fputc('\n',stdout);fflush(stdout);}
}
static id jsonSafe(id value) {                                   // drop anything JSON cannot carry (NaN, odd objects)
    if(!value)return NSNull.null;
    if([NSJSONSerialization isValidJSONObject:@[value]])return value;
    if([value isKindOfClass:NSDictionary.class]){NSMutableDictionary *d=[NSMutableDictionary dictionary];[value enumerateKeysAndObjectsUsingBlock:^(id k,id v,BOOL *stop){(void)stop;if([k isKindOfClass:NSString.class])d[k]=jsonSafe(v);}];return d;}
    if([value isKindOfClass:NSArray.class]){NSMutableArray *a=[NSMutableArray array];for(id v in value)[a addObject:jsonSafe(v)];return a;}
    if([value isKindOfClass:NSNumber.class])return isfinite([value doubleValue])?value:@0;
    return [value isKindOfClass:NSString.class]?value:[value description];
}
static NSURL *stateURL(NSDictionary *options) { return [RCDataDirectory() URLByAppendingPathComponent:[NSString stringWithFormat:@"world-%@.json",options[@"world"]]]; }
static void saveWorld(RooftopCatsRenderer *renderer, NSDictionary *options) {
    if (![options[@"persist"] boolValue] || ([options[@"syncDisplays"] boolValue] && [options[@"displayIndex"] integerValue]>0)) return;
    NSDictionary *state=renderer.stateSnapshot;
    if(state) [[NSJSONSerialization dataWithJSONObject:jsonSafe(state) options:0 error:NULL] writeToURL:stateURL(options) options:NSDataWritingAtomic error:NULL];
}

int main(int argc, const char **argv) {@autoreleasepool{
    if(argc<2){fprintf(stderr,"usage: RooftopCatsEngine <shared frame file>\n");return 2;}
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);   // frames run on this thread: it is drawing to the screen, so it must not be scheduled as background work (it matters most in Low Power Mode)
    RCAllowHighDetail=YES;                                         // the script is fast here, so the scene can be drawn at the display's own resolution
    NSString *ringPath=@(argv[1]);
    // the first stdin line says what to show: {resources, width, height, scale, timeMode, options, fps}
    char *line=NULL;size_t cap=0;ssize_t got=getline(&line,&cap,stdin);
    if(got<=0){reply(@{@"error":@"No start message"});return 1;}
    NSDictionary *start=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line length:(NSUInteger)got] options:0 error:NULL];
    if(![start isKindOfClass:NSDictionary.class]){reply(@{@"error":@"Bad start message"});return 1;}
    NSString *resources=start[@"resources"];__block NSDictionary *options=start[@"options"];
    __block RooftopCatsTimeMode mode=RooftopCatsValidTimeMode([start[@"timeMode"] integerValue]);
    __block NSSize size=NSMakeSize([start[@"width"] doubleValue],[start[@"height"] doubleValue]);__block CGFloat scale=[start[@"scale"] doubleValue];
    __block double fps=MAX(5,MIN(120,[start[@"fps"] doubleValue]?:60));
    NSDictionary *saveOptions=start[@"saveOptions"]?:options;
    NSData *saved=[saveOptions[@"persist"] boolValue]?[NSData dataWithContentsOfURL:stateURL(saveOptions)]:nil;
    id state=saved?[NSJSONSerialization JSONObjectWithData:saved options:0 error:NULL]:nil;

    NSError *error=nil;NSTimeInterval t0=NSProcessInfo.processInfo.systemUptime;
    RooftopCatsRenderer *renderer=nil;
    @autoreleasepool{   // its own pool: main's never drains, and start-up's temporaries include the whole decoded cache (about 400 MB at 2560x1440)
        NSError *e=nil;
        renderer=[[RooftopCatsRenderer alloc] initWithHTMLURL:[NSURL fileURLWithPath:[resources stringByAppendingPathComponent:@"rooftop_cats.html"]] shimURL:[NSURL fileURLWithPath:[resources stringByAppendingPathComponent:@"native-canvas.js"]] viewportSize:size scale:scale timeMode:mode options:options savedState:[state isKindOfClass:NSDictionary.class]?state:nil error:&e];
        error=e;
    }
    RCMetalScene *scene=renderer.metalScene;
    if(!renderer||!scene||!scene.width){reply(@{@"error":error.localizedDescription?:@"The scene needs Metal"});return 1;}

    // the shared ring: a header page, then three frames
    size_t stride=((scene.width*4+255)/256)*256,slotBytes=RCEnginePageRound(stride*scene.height),total=RC_ENGINE_HEADER_BYTES+slotBytes*RC_ENGINE_SLOTS;
    int fd=open(ringPath.fileSystemRepresentation,O_RDWR|O_CREAT|O_TRUNC,0600);
    if(fd<0||ftruncate(fd,(off_t)total)!=0){reply(@{@"error":@"Could not create the frame ring"});return 1;}
    void *base=mmap(NULL,total,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0);close(fd);
    if(base==MAP_FAILED){reply(@{@"error":@"Could not map the frame ring"});return 1;}
    RCEngineHeader *ring=base;memset(ring,0,sizeof(*ring));
    ring->width=(uint32_t)scene.width;ring->height=(uint32_t)scene.height;ring->stride=(uint32_t)stride;ring->slots=RC_ENGINE_SLOTS;
    ring->slotOffset=RC_ENGINE_HEADER_BYTES;ring->slotBytes=(uint32_t)slotBytes;atomic_store(&ring->latest,-1);atomic_store(&ring->reading,-1);
    NSRect rect=renderer.presentationRect;ring->rect[0]=rect.origin.x;ring->rect[1]=rect.origin.y;ring->rect[2]=rect.size.width;ring->rect[3]=rect.size.height;
    if(![scene exportFramesTo:base header:ring]){reply(@{@"error":@"Could not share frames"});return 1;}
    [renderer renderAtTime:renderer.elapsedMilliseconds error:NULL];[scene waitForGPU:NULL];
    ring->magic=RC_ENGINE_MAGIC;
    // Starting up decodes the cache and builds textures through large temporary buffers; hand those freed blocks
    // back to the system now, and once more when the first frames have settled, rather than holding them for good.
    malloc_zone_pressure_relief(NULL,0);
    for(NSNumber *after in @[@4,@20])dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(after.doubleValue*NSEC_PER_SEC)),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{malloc_zone_pressure_relief(NULL,0);});
    reply(@{@"ready":@YES,@"startupMilliseconds":@((NSProcessInfo.processInfo.systemUptime-t0)*1000),@"diagnostics":jsonSafe(renderer.diagnostics)});

    // render on a steady clock; commands arrive on stdin and are applied between frames
    // Frames run on the main thread, the one the scene's JavaScript was created on, and that thread runs a run loop:
    // JavaScriptCore schedules its garbage collections on that run loop, and without one the heap grew to about twice
    // what the scene really holds (roughly 900 MB of uncollected garbage at 2560x1440).
    dispatch_queue_t queue=dispatch_get_main_queue();
    __block BOOL paused=NO;__block NSTimeInterval lastSave=NSProcessInfo.processInfo.systemUptime,lastStatus=lastSave,statusFrom=lastSave;__block NSUInteger frames=0,framesAtStatus=0;__block double busy=0;
    __block NSDictionary *pendingOptions=nil;
    dispatch_source_t timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    void (^schedule)(void)=^{dispatch_source_set_timer(timer,DISPATCH_TIME_NOW,(uint64_t)(NSEC_PER_SEC/fps),NSEC_PER_MSEC);};
    schedule();
    dispatch_source_set_event_handler(timer,^{@autoreleasepool{
        if(paused)return;
        NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;NSError *e=nil;
        [renderer setViewportSize:size scale:scale];
        if(pendingOptions){if([renderer configureWithOptions:pendingOptions error:&e])options=pendingOptions;else reply(@{@"reload":@YES,@"error":e.localizedDescription?:@""});pendingOptions=nil;}
        BOOL ok=[renderer setTimeMode:mode error:&e]&&[renderer renderAtTime:renderer.elapsedMilliseconds error:&e];
        if(!ok){reply(@{@"error":e.localizedDescription?:@"Render failed"});return;}
        double spent=(NSProcessInfo.processInfo.systemUptime-now)*1000;busy+=spent;ring->renderMilliseconds=spent;frames++;
        NSRect r=renderer.presentationRect;ring->rect[0]=r.origin.x;ring->rect[1]=r.origin.y;ring->rect[2]=r.size.width;ring->rect[3]=r.size.height;ring->rectTime=now;
        if(now-lastStatus>=1){
            double elapsed=MAX(.001,now-statusFrom),n=MAX(1,frames-framesAtStatus);
            reply(@{@"status":jsonSafe(renderer.status),@"fps":@((frames-framesAtStatus)/elapsed),@"renderMilliseconds":@(busy/n)});
            lastStatus=statusFrom=now;framesAtStatus=frames;busy=0;
        }
        if(now-lastSave>=30){saveWorld(renderer,saveOptions);lastSave=now;}
    }});
    dispatch_resume(timer);

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        char *buffer=NULL;size_t size2=0;ssize_t n;
        while((n=getline(&buffer,&size2,stdin))>0){
            NSDictionary *m=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:buffer length:(NSUInteger)n] options:0 error:NULL];
            if(![m isKindOfClass:NSDictionary.class])continue;
            NSString *command=m[@"cmd"];
            dispatch_sync(queue,^{
                if([command isEqual:@"options"]){pendingOptions=m[@"options"];if(m[@"timeMode"])mode=RooftopCatsValidTimeMode([m[@"timeMode"] integerValue]);}
                else if([command isEqual:@"viewport"]){size=NSMakeSize([m[@"width"] doubleValue],[m[@"height"] doubleValue]);scale=[m[@"scale"] doubleValue];}
                else if([command isEqual:@"fps"]){fps=MAX(5,MIN(120,[m[@"fps"] doubleValue]));schedule();}
                else if([command isEqual:@"pause"]){paused=YES;saveWorld(renderer,saveOptions);}
                else if([command isEqual:@"resume"]){paused=NO;}
                else if([command isEqual:@"save"]){saveWorld(renderer,saveOptions);}
                else if([command isEqual:@"quit"]){saveWorld(renderer,saveOptions);exit(0);}
            });
        }
        dispatch_sync(queue,^{saveWorld(renderer,saveOptions);});   // the screensaver went away
        exit(0);
    });
    CFRunLoopRun();
}}
