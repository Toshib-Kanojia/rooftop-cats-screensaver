#import "RCEngineClient.h"
#import "RCMetalScene.h"
#import <sys/mman.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <os/log.h>

static BOOL engineBroken;                                       // once the helper fails in this process, stay in-process
@interface RCEngineClient ()
@property(nonatomic,strong) NSTask *task;
@property(nonatomic,strong) NSFileHandle *input;
@property(nonatomic,strong) NSMutableData *pending;
@property(nonatomic,strong) RCMetalScene *scene;
@property(nonatomic,copy) NSString *ringPath, *resources;
@property(nonatomic) BOOL ready, failed, quitting;
@property(nonatomic,copy) NSDictionary *status;
@property(nonatomic) double fps, renderMilliseconds, startupMilliseconds;
@property(nonatomic,copy) NSString *lastError;
@end

@implementation RCEngineClient {
    RCEngineHeader *_ring;size_t _ringBytes;
    double _pt0,_pt1;NSRect _pr0,_pr1;   // the last two pan samples
}
+ (NSString *)helperPath { return [[NSBundle bundleForClass:self].bundlePath stringByAppendingPathComponent:@"Contents/Helpers/RooftopCatsEngine"]; }
+ (BOOL)available {
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    return !engineBroken&&!env[@"ROOFTOPCATS_IN_PROCESS"]&&!env[@"ROOFTOPCATS_DISABLE_METAL"]&&[NSFileManager.defaultManager isExecutableFileAtPath:self.helperPath];
}
+ (void)markUnavailable { engineBroken=YES; }

- (instancetype)initWithResources:(NSString *)resources size:(NSSize)size scale:(CGFloat)scale timeMode:(RooftopCatsTimeMode)mode options:(NSDictionary *)options saveOptions:(NSDictionary *)saveOptions {
    if(!(self=[super init]))return nil;
    static NSUInteger counter=0;
    _resources=[resources copy];_pending=[NSMutableData data];
    _ringPath=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"rooftopcats-%d-%lu.frames",getpid(),(unsigned long)++counter]];
    NSTask *task=[NSTask new];task.executableURL=[NSURL fileURLWithPath:RCEngineClient.helperPath];task.arguments=@[_ringPath];
    NSPipe *toEngine=[NSPipe pipe],*fromEngine=[NSPipe pipe];
    fcntl(toEngine.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1);   // a dead engine must never take the screensaver down with SIGPIPE
    task.standardInput=toEngine;task.standardOutput=fromEngine;task.standardError=[NSFileHandle fileHandleWithNullDevice];
    task.qualityOfService=NSQualityOfServiceUserInteractive;
    __weak RCEngineClient *weak=self;
    fromEngine.fileHandleForReading.readabilityHandler=^(NSFileHandle *handle){
        NSData *chunk=handle.availableData;RCEngineClient *me=weak;
        if(!chunk.length){handle.readabilityHandler=nil;return;}
        if(me)[me receive:chunk];
    };
    task.terminationHandler=^(NSTask *ended){
        dispatch_async(dispatch_get_main_queue(),^{RCEngineClient *me=weak;if(me&&!me.quitting)[me fail:[NSString stringWithFormat:@"The engine stopped (%d)",ended.terminationStatus]];});
    };
    _task=task;_input=toEngine.fileHandleForWriting;
    NSError *error=nil;
    if(![task launchAndReturnError:&error]){dispatch_async(dispatch_get_main_queue(),^{[weak fail:error.localizedDescription?:@"The engine could not start"];});return self;}
    [self send:@{@"resources":resources,@"width":@(size.width),@"height":@(size.height),@"scale":@(scale),@"timeMode":@(mode),@"options":options?:@{},@"saveOptions":saveOptions?:options?:@{},@"fps":@60}];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(75*NSEC_PER_SEC)),dispatch_get_main_queue(),^{RCEngineClient *me=weak;if(me&&!me.ready&&!me.failed)[me fail:@"The engine took too long to start"];});
    return self;
}
- (void)send:(NSDictionary *)message {
    if(self.failed||!self.input)return;
    NSMutableData *line=[[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL] mutableCopy];if(!line)return;
    [line appendBytes:"\n" length:1];
    if(write(self.input.fileDescriptor,line.bytes,line.length)!=(ssize_t)line.length&&!self.quitting)
        dispatch_async(dispatch_get_main_queue(),^{[self fail:@"The engine stopped listening"];});
}
- (void)receive:(NSData *)chunk {                               // on the pipe's queue: split into lines, handle each on main
    NSMutableArray *lines=[NSMutableArray array];
    @synchronized(self.pending){
        [self.pending appendData:chunk];
        while(YES){
            NSRange nl=[self.pending rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0,self.pending.length)];
            if(nl.location==NSNotFound)break;
            [lines addObject:[self.pending subdataWithRange:NSMakeRange(0,nl.location)]];
            [self.pending replaceBytesInRange:NSMakeRange(0,nl.location+1) withBytes:NULL length:0];
        }
    }
    for(NSData *data in lines){
        NSDictionary *m=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];if(![m isKindOfClass:NSDictionary.class])continue;
        dispatch_async(dispatch_get_main_queue(),^{[self handle:m];});
    }
}
- (void)handle:(NSDictionary *)m {
    if(self.failed)return;
    if(m[@"ready"]){
        int fd=open(self.ringPath.fileSystemRepresentation,O_RDWR);
        struct stat st;if(fd<0||fstat(fd,&st)!=0||st.st_size<RC_ENGINE_HEADER_BYTES){if(fd>=0)close(fd);[self fail:@"The engine's frames are missing"];return;}
        void *base=mmap(NULL,(size_t)st.st_size,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0);close(fd);unlink(self.ringPath.fileSystemRepresentation);
        if(base==MAP_FAILED){[self fail:@"Could not map the engine's frames"];return;}
        _ring=base;_ringBytes=(size_t)st.st_size;
        NSError *error=nil;NSURL *shader=[NSURL fileURLWithPath:[self.resources stringByAppendingPathComponent:@"RooftopScene.metal"]];
        self.scene=[[RCMetalScene alloc] initRemoteWithShaderURL:shader header:_ring error:&error];
        if(!self.scene){[self fail:error.localizedDescription?:@"Could not show the engine's frames"];return;}
        self.startupMilliseconds=[m[@"startupMilliseconds"] doubleValue];self.ready=YES;
        os_log(OS_LOG_DEFAULT,"RooftopCats: engine ready in %.0f ms (JIT process)",self.startupMilliseconds);
        if(self.onReady)self.onReady(self);
    }else if(m[@"status"]){
        self.status=[m[@"status"] isKindOfClass:NSDictionary.class]?m[@"status"]:nil;self.fps=[m[@"fps"] doubleValue];self.renderMilliseconds=[m[@"renderMilliseconds"] doubleValue];
        if(self.onStatus)self.onStatus(self);
    }else if(m[@"error"]){
        if(!self.ready)[self fail:m[@"error"]];else{self.lastError=m[@"error"];os_log(OS_LOG_DEFAULT,"RooftopCats: engine error: %{public}@",self.lastError);if(m[@"reload"]&&self.onFailure)self.onFailure(self);}
    }
}
- (void)fail:(NSString *)reason {
    if(self.failed||self.quitting)return;
    self.failed=YES;self.lastError=reason;os_log(OS_LOG_DEFAULT,"RooftopCats: engine unavailable, drawing in-process: %{public}@",reason);
    if(!self.ready)engineBroken=YES;                            // it never came up: don't keep trying in this process
    if(self.task.running)[self.task terminate];
    if(self.onFailure)self.onFailure(self);
}
- (NSRect)presentationRect {                                    // the camera pan, predicted for this very moment from the engine's last two frames
    if(!_ring)return NSZeroRect;
    NSRect r=NSMakeRect(_ring->rect[0],_ring->rect[1],_ring->rect[2],_ring->rect[3]);double t=_ring->rectTime;
    if(t>_pt1){_pt0=_pt1;_pr0=_pr1;_pt1=t;_pr1=r;}
    double dt=_pt1-_pt0,ahead=NSProcessInfo.processInfo.systemUptime-_pt1;
    if(_pt0<=0||dt<=0.001||dt>0.25||ahead<0||ahead>0.1||!NSEqualSizes(_pr0.size,_pr1.size))return r;
    double k=ahead/dt;return NSMakeRect(_pr1.origin.x+(_pr1.origin.x-_pr0.origin.x)*k,_pr1.origin.y+(_pr1.origin.y-_pr0.origin.y)*k,r.size.width,r.size.height);
}
- (void)setOptions:(NSDictionary *)options timeMode:(RooftopCatsTimeMode)mode { [self send:@{@"cmd":@"options",@"options":options?:@{},@"timeMode":@(mode)}]; }
- (void)setViewportSize:(NSSize)size scale:(CGFloat)scale { [self send:@{@"cmd":@"viewport",@"width":@(size.width),@"height":@(size.height),@"scale":@(scale)}]; }
- (void)setFramesPerSecond:(double)fps { [self send:@{@"cmd":@"fps",@"fps":@(fps)}]; }
- (void)pause { [self send:@{@"cmd":@"pause"}]; }
- (void)resume { [self send:@{@"cmd":@"resume"}]; }
- (void)quit { [self send:@{@"cmd":@"quit"}];self.quitting=YES;NSTask *t=self.task;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(3*NSEC_PER_SEC)),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{if(t.running)[t terminate];}); }
- (void)dealloc { if(!self.quitting&&self.task.running)[self quit]; }   // the mapping stays: a drawable may still be reading it
@end
