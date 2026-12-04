#import "RooftopCatsOptions.h"
#import <CommonCrypto/CommonDigest.h>
#import <math.h>
NSDictionary *RCDefaultOptions(void) {
 return @{ @"experience":@"everyday", @"festival":@"auto", @"skyEvents":@"sometimes", @"trainRepairs":@"sometimes", @"liveCity":@"", @"world":@"rooftops", @"weather":@"auto", @"intensity":@1, @"season":@"auto", @"hemisphere":@"north", @"activity":@"everyday", @"camera":@"wide", @"quality":@"smooth", @"art":@"detailed", @"detail":@"auto", @"renderer":@"cpu", @"customHour":@18, @"cycleMinutes":@8, @"transitions":@YES, @"motion":@YES, @"lightning":@YES, @"softLights":@NO, @"audio":@NO, @"rainVolume":@0.25, @"cityVolume":@0.15, @"birdsVolume":@0.2, @"persist":@YES, @"syncDisplays":@YES, @"displayIndex":@0, @"catNames":@[], @"catCoats":@[] };
}
NSDictionary *RCNormalizeOptions(id value) {
 NSMutableDictionary *result=[RCDefaultOptions() mutableCopy];
 if([value isKindOfClass:NSDictionary.class]) for(NSString *key in result.allKeys){id v=value[key], d=result[key];if(([d isKindOfClass:NSNumber.class]&&[v isKindOfClass:NSNumber.class])||([d isKindOfClass:NSString.class]&&[v isKindOfClass:NSString.class])||([d isKindOfClass:NSArray.class]&&[v isKindOfClass:NSArray.class]))result[key]=v;}

 NSDictionary *choices=@{@"experience":@[@"everyday",@"monsoon",@"last-train",@"morning",@"winter",@"lanterns"],@"festival":@[@"auto",@"on",@"off"],@"skyEvents":@[@"off",@"sometimes",@"often"],@"trainRepairs":@[@"off",@"sometimes",@"often"],@"world":@[@"rooftops",@"greenhouse",@"harbor",@"bookshop"],@"weather":@[@"auto",@"live",@"clear",@"cloudy",@"drizzle",@"rain",@"storm",@"flurries",@"snow"],@"season":@[@"auto",@"spring",@"summer",@"autumn",@"winter"],@"hemisphere":@[@"north",@"south"],@"activity":@[@"sleepy",@"everyday",@"lively"],@"camera":@[@"wide",@"terrace",@"train",@"cats"],@"quality":@[@"quiet",@"balanced",@"smooth"],@"art":@[@"classic",@"refined",@"detailed"],@"detail":@[@"auto",@"standard",@"high",@"ultra"],@"renderer":@[@"cpu",@"metal"]};
 for(NSString *key in choices)if(![choices[key] containsObject:result[key]])result[key]=RCDefaultOptions()[key];
 NSDictionary *ranges=@{@"customHour":@[@0,@23.99],@"cycleMinutes":@[@1,@60],@"intensity":@[@0,@2],@"rainVolume":@[@0,@1],@"cityVolume":@[@0,@1],@"birdsVolume":@[@0,@1],@"displayIndex":@[@0,@15]};
 for(NSString *key in ranges){double v=[result[key] doubleValue];NSArray *r=ranges[key];result[key]=@(isfinite(v)?MAX([r[0] doubleValue],MIN([r[1] doubleValue],v)):[RCDefaultOptions()[key] doubleValue]);}
 for(NSString *key in @[@"transitions",@"motion",@"lightning",@"softLights",@"audio",@"persist",@"syncDisplays"])result[key]=@([result[key] boolValue]);
 {NSString *city=[result[@"liveCity"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];result[@"liveCity"]=[city substringToIndex:MIN(64,city.length)];}
 for(NSString *key in @[@"catNames",@"catCoats"]){NSMutableArray *items=[NSMutableArray array];for(id v in result[key]){if(items.count==10)break;NSString *text=[v isKindOfClass:NSString.class]?v:@"";[items addObject:[text substringToIndex:MIN(32,text.length)]];}result[key]=items;}
 return result;
}
BOOL RCAllowHighDetail=NO;
NSInteger RCRenderScaleFor(NSSize size, CGFloat scale, NSDictionary *options) {
 NSInteger forced=[NSProcessInfo.processInfo.environment[@"ROOFTOPCATS_RENDER_SCALE"] integerValue];
 if(forced>=1&&forced<=5)return forced;                          // tests and the build's bake
 if(!RCAllowHighDetail||[options[@"art"] isEqual:@"classic"])return 3;   // the classic art's sprites are drawn for 1920x1080
 NSString *detail=options[@"detail"];
 if([detail isEqual:@"standard"])return 3;
 if([detail isEqual:@"high"])return 4;
 if([detail isEqual:@"ultra"])return 5;
 // automatic: the scene fills the screen (cover fit), so find how far 1920x1080 would be stretched and
 // add pixels until one scene pixel covers at most about 1.2 screen pixels
 double need=MAX(size.width*MAX(1,scale)/640.0,size.height*MAX(1,scale)/360.0);
 NSInteger most=[options[@"world"] isEqual:@"harbor"]?3:5,s=3;   // the harbor's water costs too much per pixel to hold 60 fps any finer (measured 19-26 ms at scale 4)
 while(s<most&&need/s>1.2)s++;
 return s;
}
NSURL *RCDataDirectory(void) {
 NSString *override=NSProcessInfo.processInfo.environment[@"ROOFTOPCATS_DATA_DIR"];
 NSURL *url=override.length?[NSURL fileURLWithPath:override]:[[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Rooftop Cats"];
 [NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:nil];return url;
}
NSString *RCCacheKey(NSDictionary *options, NSInteger mode) {
 NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"version":@"full-art-1.3.1",@"options":options?:@{},@"mode":@(mode)} options:NSJSONWritingSortedKeys error:nil];
 unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
 NSMutableString *key=[NSMutableString string];for(int i=0;i<12;i++)[key appendFormat:@"%02x",hash[i]];return key;
}
NSArray *RCBuiltInFavorites(void) {return @[
 @{@"name":@"Rainy Midnight",@"time":@2,@"options":@{@"weather":@"rain",@"activity":@"sleepy",@"softLights":@YES}},
 @{@"name":@"Sunny Sunday",@"time":@1,@"options":@{@"weather":@"clear",@"season":@"summer",@"world":@"greenhouse"}},
 @{@"name":@"Monsoon Evening",@"time":@0,@"options":@{@"experience":@"monsoon",@"world":@"rooftops"}},
 @{@"name":@"Lantern Gathering",@"time":@0,@"options":@{@"experience":@"lanterns",@"activity":@"lively"}},
 @{@"name":@"Harbor Dawn",@"time":@3,@"options":@{@"world":@"harbor",@"weather":@"clear"}},
 @{@"name":@"Bookshop After Dark",@"time":@2,@"options":@{@"world":@"bookshop",@"weather":@"drizzle"}}];}
