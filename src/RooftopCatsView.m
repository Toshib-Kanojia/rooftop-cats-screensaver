#import "RooftopCatsView.h"
#import "RooftopCatsOptions.h"
#import "RCAmbience.h"
#import "RCMetalPresenter.h"
#import "RCMetalScene.h"
#import "RCSceneCache.h"
#import "RCLiveWeather.h"
#import "RCEngineClient.h"
#import <ImageIO/ImageIO.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <os/log.h>

static NSMutableDictionary *warmScenes, *warmEngines;   // parked in-process scenes, and parked engine processes
static NSMutableDictionary *warmSince;                 // when each warm scene was parked, for releasing idle ones
static dispatch_semaphore_t sceneBuilds;               // one cold scene build at a time, so copies don't fight for the CPU
static NSString *const SettingsChanged = @"com.toshib.rooftopcats.settingsChanged";
static NSTimeInterval now(void) { return NSProcessInfo.processInfo.systemUptime; }
// What the scene sees: "Real-time" weather becomes the latest reading for the chosen city (automatic until it arrives).
static NSDictionary *sceneOptions(NSDictionary *options) {
    if(![options[@"weather"] isEqual:@"live"])return options;
    NSMutableDictionary *o=[options mutableCopy];NSString *reading=[RCLiveWeather shared].weather;
    o[@"weather"]=[options[@"liveCity"] length]&&reading?reading:@"auto";return o;
}
static void followLiveWeather(NSDictionary *options) { [[RCLiveWeather shared] setCity:[options[@"weather"] isEqual:@"live"]?options[@"liveCity"]:@""]; }
static NSURL *stateURL(NSDictionary *options) { return [RCDataDirectory() URLByAppendingPathComponent:[NSString stringWithFormat:@"world-%@.json",options[@"world"]]]; }
static void saveWorld(RooftopCatsRenderer *renderer, NSDictionary *options) {
    if (![options[@"persist"] boolValue] || ([options[@"syncDisplays"] boolValue] && [options[@"displayIndex"] integerValue]>0)) return;
    NSDictionary *state=renderer.stateSnapshot;
    if(state) [[NSJSONSerialization dataWithJSONObject:state options:0 error:NULL] writeToURL:stateURL(options) options:NSDataWritingAtomic error:NULL];
}
@interface RooftopCatsView ()
@property (nonatomic, strong) RCEngineClient *engine;                // the scene runs in its own JIT process; nil when drawing in-process
@property (nonatomic, copy) NSDictionary *engineOptions;
@property (nonatomic) RooftopCatsTimeMode engineMode;
@property (nonatomic) NSSize engineSize;
@property (nonatomic) NSUInteger engineShownFrame;
@end
@implementation RooftopCatsView
// As soon as the screensaver bundle loads, start compiling the shared Metal pipelines and decoding the
// startup cache in the background, so both are ready (or nearly) by the time the first view asks.
+ (void)load {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{@autoreleasepool{
        NSBundle *bundle=[NSBundle bundleForClass:RooftopCatsView.class];NSDictionary *env=NSProcessInfo.processInfo.environment;
        if(!env[@"ROOFTOPCATS_BAKE_DIR"]&&!env[@"ROOFTOPCATS_DISABLE_METAL"])RCPrepareMetalPipelines([bundle URLForResource:@"RooftopScene" withExtension:@"metal"]);
        RCPrepareSceneCache([bundle URLForResource:@"rooftop_cats" withExtension:@"html"]);
    }});
}
+ (void)initialize { if(self==RooftopCatsView.class){warmScenes=[NSMutableDictionary dictionary];warmEngines=[NSMutableDictionary dictionary];warmSince=[NSMutableDictionary dictionary];sceneBuilds=dispatch_semaphore_create(1);} }
// Small System Settings gallery thumbnails build after the big preview, at lower priority.
- (BOOL)isThumbnail { return self.isPreview&&self.bounds.size.width<480; }
- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)isPreview {
    if ((self=[super initWithFrame:frame isPreview:isPreview])) {
        self.animationTimeInterval=1.0/30;self.wantsLayer=YES;self.layer.backgroundColor=NSColor.blackColor.CGColor;
        _renderQueue=dispatch_queue_create("com.toshib.rooftopcats.render",DISPATCH_QUEUE_SERIAL);
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(screenSaverWillStop:) name:@"com.apple.screensaver.willstop" object:nil];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(settingsDidChange:) name:SettingsChanged object:nil];
        __weak RooftopCatsView *weakSelf=self;
        _watchdog=[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer){(void)timer;[weakSelf monitor];}];
        [self loadScene];
    }return self;
}
- (BOOL)isFlipped { return YES; }
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];if(self.options){NSMutableDictionary *options=[self.options mutableCopy];NSUInteger index=[NSScreen.screens indexOfObject:self.window.screen?:NSScreen.mainScreen];options[@"displayIndex"]=@(index==NSNotFound?0:index);self.options=options;}
}
- (NSUserDefaults *)preferences {
    if(!_preferences){_preferences=[ScreenSaverDefaults defaultsForModuleWithName:@"com.toshib.rooftopcats"];[_preferences registerDefaults:@{@"TimeMode":@0}];}return _preferences;
}
- (NSDictionary *)currentOptions {
    NSMutableDictionary *value=[RCNormalizeOptions([self.preferences dictionaryForKey:@"OptionsV4"]) mutableCopy];
    NSUInteger index=[NSScreen.screens indexOfObject:self.window.screen ?: NSScreen.mainScreen];
    value[@"displayIndex"]=@(index==NSNotFound?0:index);return value;
}
- (void)loadScene {
    if(self.sceneLoaded)return;
    self.sceneLoaded=YES;self.sceneReady=NO;self.framePending=YES;self.displayedFrames=0;self.lastRenderError=nil;
    self.configuredTimeMode=RooftopCatsValidTimeMode([self.preferences integerForKey:@"TimeMode"]);
    self.options=[self currentOptions];self.startedAt=self.pendingSince=now();self.lastStatusAt=self.startedAt;self.lastSaveAt=self.startedAt;self.sampledFrames=0;
    [self updateCadence];
    followLiveWeather(self.options);
    NSUInteger generation=++self.sceneGeneration;NSDictionary *options=self.options,*shown=sceneOptions(options);RooftopCatsTimeMode mode=self.configuredTimeMode;
    NSBundle *bundle=[NSBundle bundleForClass:RooftopCatsView.class];
    NSURL *html=[bundle URLForResource:@"rooftop_cats" withExtension:@"html"],*shim=[bundle URLForResource:@"native-canvas" withExtension:@"js"];
    NSSize size=self.bounds.size;CGFloat scale=self.window.backingScaleFactor?:1;
    __weak RooftopCatsView *weakSelf=self;BOOL thumbnail=self.isThumbnail;
    if(!thumbnail&&RCEngineClient.available){[self startEngineWithOptions:options shown:shown mode:mode size:size scale:scale];return;}
    dispatch_block_t build=^{ @autoreleasepool {
        RooftopCatsView *owner=weakSelf;if(!owner||owner.sceneGeneration!=generation)return;owner=nil;   // view gone or reloaded meanwhile
        NSError *error=nil;NSString *key=RCCacheKey(options,mode);RooftopCatsRenderer *renderer;BOOL warm=NO;
        @synchronized(warmScenes){renderer=warmScenes[key];[warmScenes removeObjectForKey:key];[warmSince removeObjectForKey:key];}
        if(!renderer){
            dispatch_semaphore_wait(sceneBuilds,DISPATCH_TIME_FOREVER);
            @synchronized(warmScenes){renderer=warmScenes[key];[warmScenes removeObjectForKey:key];[warmSince removeObjectForKey:key];}   // another view may have just parked one
            if(!renderer){
                NSData *data=[options[@"persist"] boolValue]?[NSData dataWithContentsOfURL:stateURL(options)]:nil;
                id state=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
                renderer=[[RooftopCatsRenderer alloc] initWithHTMLURL:html shimURL:shim viewportSize:size scale:scale timeMode:mode options:shown savedState:[state isKindOfClass:NSDictionary.class]?state:nil error:&error];
            }else warm=YES;
            dispatch_semaphore_signal(sceneBuilds);
        }else warm=YES;
        if(warm){[renderer setViewportSize:size scale:scale];[renderer renderAtTime:renderer.elapsedMilliseconds error:&error];}
        BOOL metal=renderer.metalScene.frames>0;CGImageRef image=metal?NULL:[renderer copyFrameWithError:&error];NSRect rect=renderer.presentationRect;NSDictionary *status=renderer.status;
        NSDictionary *startup=warm?nil:renderer.diagnostics[@"startup"];NSDictionary *gpu=warm?nil:renderer.diagnostics[@"metal"];
        dispatch_async(dispatch_get_main_queue(), ^{
            RooftopCatsView *v=weakSelf;if(v&&v.sceneGeneration==generation){v.renderer=renderer;v.sceneReady=metal||image!=NULL;v.framePending=NO;v.sceneStatus=status;v.renderedTimeMode=mode;if(metal)[v displayMetalScene:renderer.metalScene rect:rect];else [v displayFrame:image rect:rect error:error];if(mode!=v.configuredTimeMode)[v requestFrame];
                os_log(OS_LOG_DEFAULT,"RooftopCats: first frame %.0f ms (%{public}s%{public}s), cache %.0f ms, gpu wait %.0f ms, script %.0f ms, baked %d, pipelines %.0f ms%{public}s",
                       (now()-v.startedAt)*1000,warm?"warm":"cold",thumbnail?", thumbnail":"",[startup[@"cacheLoadMs"] doubleValue],[startup[@"GPUWaitAfterCacheMs"] doubleValue],[startup[@"scriptMs"] doubleValue],[startup[@"baked"] boolValue],
                       [gpu[@"setupMilliseconds"] doubleValue],[gpu[@"pipelinesFromArchive"] boolValue]?" from archive":"");
                if(error)os_log(OS_LOG_DEFAULT,"RooftopCats: scene error: %{public}@",error.localizedDescription);}
            if(image)CGImageRelease(image);
        });
    }};
    if(thumbnail)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1.5*NSEC_PER_SEC)),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{dispatch_async(weakSelf.renderQueue?:dispatch_get_global_queue(QOS_CLASS_UTILITY,0),build);});
    else dispatch_async(self.renderQueue,build);
}
// The JIT engine: a parked one for the same scene is resumed, otherwise a new process starts. If it cannot run,
// the view falls back to drawing in-process for the rest of this session.
- (void)startEngineWithOptions:(NSDictionary *)options shown:(NSDictionary *)shown mode:(RooftopCatsTimeMode)mode size:(NSSize)size scale:(CGFloat)scale {
    NSString *key=RCCacheKey(options,mode);RCEngineClient *engine;
    @synchronized(warmEngines){engine=warmEngines[key];[warmEngines removeObjectForKey:key];}
    if(engine.failed)engine=nil;
    self.engineOptions=shown;self.engineMode=mode;self.engineSize=size;self.engineShownFrame=0;
    if(engine){[engine setViewportSize:size scale:scale];[engine setOptions:shown timeMode:mode];[engine resume];}
    else engine=[[RCEngineClient alloc] initWithResources:[NSBundle bundleForClass:RooftopCatsView.class].resourcePath size:size scale:scale timeMode:mode options:shown saveOptions:options];
    self.engine=engine;[engine setFramesPerSecond:1/self.animationTimeInterval];
    __weak RooftopCatsView *weakSelf=self;
    engine.onReady=^(RCEngineClient *e){RooftopCatsView *v=weakSelf;if(v&&v.engine==e)[v engineIsReady];};
    engine.onStatus=^(RCEngineClient *e){RooftopCatsView *v=weakSelf;if(!v||v.engine!=e||!e.status)return;
        v.sceneStatus=e.status;v.measuredFPS=e.fps;v.renderMilliseconds=e.renderMilliseconds;v.lastStatusAt=now();[[RCAmbience shared] updateOwner:v options:sceneOptions(v.options) status:e.status];};
    engine.onFailure=^(RCEngineClient *e){RooftopCatsView *v=weakSelf;[RCEngineClient markUnavailable];if(!v||v.engine!=e)return;
        v.engine=nil;v.sceneLoaded=NO;v.sceneReady=NO;[v loadScene];};          // carry on in-process
    if(engine.ready)[self engineIsReady];
}
- (void)engineIsReady {
    self.sceneReady=YES;self.framePending=NO;self.renderedTimeMode=self.engineMode;
    [self displayMetalScene:self.engine.scene rect:self.engine.presentationRect];
    os_log(OS_LOG_DEFAULT,"RooftopCats: first frame %.0f ms (engine process, JIT)",(now()-self.startedAt)*1000);
}
- (void)displayFrame:(CGImageRef)image rect:(NSRect)rect error:(NSError *)error {
    if(error){self.lastRenderError=error.localizedDescription;NSLog(@"Rooftop Cats: %@",self.lastRenderError);}
    if(image){if(!self.displayedFrames)self.firstLiveMilliseconds=(now()-self.startedAt)*1000;self.frameImage=[[NSImage alloc] initWithCGImage:image size:NSZeroSize];self.frameRect=rect;self.displayedFrames++;
        if([self.options[@"renderer"] isEqual:@"metal"]){
            if(!self.metalPresenter)self.metalPresenter=[[RCMetalPresenter alloc] initWithParent:self.layer];
            [self.metalPresenter present:image inRect:rect bounds:self.bounds scale:self.window.backingScaleFactor?:1];
        }else{[self.metalPresenter detach];self.metalPresenter=nil;}
    }
    self.needsDisplay=YES;
}
- (void)displayMetalScene:(RCMetalScene *)scene rect:(NSRect)rect {
    if(!self.window||NSIsEmptyRect(self.bounds))return;   // no drawable yet: drawing now only fails and drops the frame
    if(!self.displayedFrames)self.firstLiveMilliseconds=(now()-self.startedAt)*1000;
    if(!self.metalCanvas){self.metalCanvas=[[RCMetalCanvas alloc] initWithFrame:self.bounds device:scene.device];self.metalCanvas.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;[self addSubview:self.metalCanvas];}
    self.metalCanvas.scene=scene;self.metalCanvas.sceneRect=rect;self.metalCanvas.hidden=NO;
    [self.metalCanvas draw];self.displayedFrames++;
    if(!self.firstVisualMilliseconds)self.firstVisualMilliseconds=(now()-self.startedAt)*1000;
}
- (void)unloadScene {
    RooftopCatsRenderer *renderer=self.renderer;NSDictionary *options=self.options;NSString *key=RCCacheKey(options,self.configuredTimeMode);
    RCEngineClient *engine=self.engine;self.engine=nil;
    if(engine){                                                  // park it paused (it saves the world) so the next start is instant
        if(engine.ready&&!engine.failed){
            [engine pause];
            @synchronized(warmEngines){RCEngineClient *old=warmEngines[key];if(old&&old!=engine)[old quit];
                if(warmEngines.count>=2){NSString *first=warmEngines.allKeys.firstObject;[warmEngines[first] quit];[warmEngines removeObjectForKey:first];}
                warmEngines[key]=engine;}
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(600*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                @synchronized(warmEngines){if(warmEngines[key]==engine){[engine quit];[warmEngines removeObjectForKey:key];}}
            });
        }else [engine quit];
    }
    self.sceneGeneration++;self.sceneLoaded=NO;self.sceneReady=NO;self.framePending=NO;self.renderer=nil;
    self.metalCanvas.hidden=YES;
    [[RCAmbience shared] removeOwner:self];
    if(renderer)dispatch_async(self.renderQueue, ^{@autoreleasepool{
        saveWorld(renderer,options);
        @synchronized(warmScenes){if(warmScenes.count>=2){NSString *old=warmScenes.allKeys.firstObject;[warmScenes removeObjectForKey:old];[warmSince removeObjectForKey:old];}warmScenes[key]=renderer;warmSince[key]=@(now());}
        // a parked scene makes the next start near-instant; after ten idle minutes give its memory back
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(600*NSEC_PER_SEC)),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            @synchronized(warmScenes){NSNumber *since=warmSince[key];if(since&&now()-since.doubleValue>=599){[warmScenes removeObjectForKey:key];[warmSince removeObjectForKey:key];}}
        });
    }});
}
- (void)reloadScene { [self unloadScene];[self loadScene]; }
- (void)screenSaverWillStop:(NSNotification *)note { if(!self.isPreview)[self stopAnimation]; }
- (void)startAnimation { [super startAnimation];[self loadScene]; }
- (void)stopAnimation { [super stopAnimation];[self unloadScene]; }
- (void)animateOneFrame { if(self.isAnimating)[self requestFrame]; }
- (void)requestFrame {
    if(self.engine){                                             // the engine renders on its own clock: pass on changes, show its newest frame
        RCEngineClient *e=self.engine;if(!e.ready||!self.sceneReady)return;
        NSDictionary *options=sceneOptions(self.options);RooftopCatsTimeMode mode=self.configuredTimeMode;NSSize size=self.bounds.size;
        if(![options isEqual:self.engineOptions]||mode!=self.engineMode){self.engineOptions=options;self.engineMode=mode;[e setOptions:options timeMode:mode];self.renderedTimeMode=mode;}
        if(!NSEqualSizes(size,self.engineSize)){self.engineSize=size;[e setViewportSize:size scale:self.window.backingScaleFactor?:1];}
        self.engineShownFrame=e.scene.frames;[self displayMetalScene:e.scene rect:e.presentationRect];   // every refresh: the pan glides even between the engine's frames
        return;
    }
    if(!self.sceneReady||self.framePending)return;
    self.framePending=YES;self.pendingSince=now();NSUInteger generation=self.sceneGeneration;RooftopCatsRenderer *renderer=self.renderer;
    NSSize size=self.bounds.size;CGFloat scale=self.window.backingScaleFactor?:1;RooftopCatsTimeMode mode=self.configuredTimeMode;NSDictionary *options=sceneOptions(self.options);
    BOOL sample=now()-self.lastStatusAt>=1,save=now()-self.lastSaveAt>=30;if(save)self.lastSaveAt=now();
    __weak RooftopCatsView *weakSelf=self;
    dispatch_async(self.renderQueue, ^{@autoreleasepool{
        NSError *error=nil;NSTimeInterval start=now();[renderer setViewportSize:size scale:scale];
        BOOL ok=[renderer configureWithOptions:options error:&error]&&[renderer setTimeMode:mode error:&error]&&[renderer renderAtTime:renderer.elapsedMilliseconds error:&error];
        BOOL metal=ok&&renderer.metalScene!=nil;CGImageRef image=ok&&!metal?[renderer copyFrameWithError:&error]:NULL;NSRect rect=renderer.presentationRect;NSDictionary *status=sample?renderer.status:nil;
        if(save)saveWorld(renderer,options);double elapsed=(now()-start)*1000;
        dispatch_async(dispatch_get_main_queue(), ^{
            RooftopCatsView *v=weakSelf;if(v&&generation==v.sceneGeneration){v.framePending=NO;v.renderMilliseconds=elapsed;v.renderedTimeMode=mode;
                if(status){v.sceneStatus=status;v.measuredFPS=(v.displayedFrames-v.sampledFrames)/MAX(.001,now()-v.lastStatusAt);v.lastStatusAt=now();v.sampledFrames=v.displayedFrames;[[RCAmbience shared] updateOwner:v options:options status:status];}
                if(metal)[v displayMetalScene:renderer.metalScene rect:rect];else [v displayFrame:image rect:rect error:error];if(mode!=v.configuredTimeMode)[v requestFrame];
            }if(image)CGImageRelease(image);
        });
    }});
}
- (void)monitor {
    if(!self.sceneLoaded)return;
    if(now()-self.lastPowerAt>30)[self updateCadence];
    // Never abandon a busy worker and start another renderer beside it. A slow
    // host used to multiply CPU work on every watchdog retry. Completed render
    // errors still recover; pending work remains bounded to one worker per view.
    if(self.framePending)return;
    if(self.lastRenderError&&self.recoveries<2){
        self.recoveries++;self.sceneGeneration++;self.sceneLoaded=NO;self.sceneReady=NO;self.framePending=NO;self.renderer=nil;
        self.renderQueue=dispatch_queue_create("com.toshib.rooftopcats.recovery",DISPATCH_QUEUE_SERIAL);[self loadScene];
    }
}
- (void)updateCadence {
    self.lastPowerAt=now();double fps=60;
    NSProcessInfo *process=NSProcessInfo.processInfo;BOOL low=NO;if(@available(macOS 12.0,*))low=process.lowPowerModeEnabled;
    // On battery it keeps the full frame rate. Low Power Mode halves it to a steady 30 (the slowed chip holds that
    // easily and it still saves power); only a machine that is running hot drops further, to 15.
    if(low)fps=MIN(fps,30);
    if(process.thermalState>=NSProcessInfoThermalStateSerious)fps=MIN(fps,15);
    self.animationTimeInterval=1/fps;[self.engine setFramesPerSecond:fps];
}
- (void)settingsDidChange:(NSNotification *)notification {
    [self.preferences synchronize];                       // pick up what the Options window just saved, possibly in another process
    NSDictionary *next=[self currentOptions];BOOL reload=![next[@"world"] isEqual:self.options[@"world"]]||![next[@"art"] isEqual:self.options[@"art"]]||![next[@"detail"] isEqual:self.options[@"detail"]]||([next[@"experience"] isEqual:@"lanterns"]!=[self.options[@"experience"] isEqual:@"lanterns"]);
    if(reload&&self.sceneLoaded){[self unloadScene];[self loadScene];}
    else{self.configuredTimeMode=RooftopCatsValidTimeMode([self.preferences integerForKey:@"TimeMode"]);self.options=next;followLiveWeather(next);[self updateCadence];[self requestFrame];}
    if(![next[@"audio"] boolValue])[[RCAmbience shared] removeOwner:self];
}
- (NSDictionary *)diagnosticReport {
    return @{@"version":[NSBundle bundleForClass:RooftopCatsView.class].infoDictionary[@"CFBundleShortVersionString"]?:@"development",@"build":[NSBundle bundleForClass:RooftopCatsView.class].infoDictionary[@"CFBundleVersion"]?:@"0",@"ready":@(self.sceneReady),@"firstVisualMilliseconds":@(self.firstVisualMilliseconds),@"firstLiveMilliseconds":@(self.firstLiveMilliseconds),@"frames":@(self.displayedFrames),@"fps":@(self.measuredFPS),@"targetFPS":@(1/self.animationTimeInterval),@"renderMilliseconds":@(self.renderMilliseconds),@"recoveries":@(self.recoveries),@"lastError":self.lastRenderError?:@"",@"presentation":self.metalCanvas.scene?@"MetalKit GPU":self.metalPresenter.active?@"Metal display":@"CPU",@"presentedFrames":@(self.metalCanvas.presentedFrames),@"displayTiming":self.metalCanvas.presentationDiagnostics?:@{},@"outputSize":self.metalCanvas?@[@(self.metalCanvas.drawableSize.width),@(self.metalCanvas.drawableSize.height)]:@[],@"gpu":(self.engine?self.engine.scene.diagnostics:self.renderer.metalScene.diagnostics)?:@{},@"engine":self.engine?@{@"ready":@(self.engine.ready),@"fps":@(self.engine.fps),@"renderMilliseconds":@(self.engine.renderMilliseconds),@"startupMilliseconds":@(self.engine.startupMilliseconds),@"lastError":self.engine.lastError?:@""}:@{@"inProcess":@YES},@"audioError":[RCAmbience shared].lastError?:@"",@"scene":self.sceneStatus?:@{},@"options":self.options?:@{}};
}
- (void)drawRect:(NSRect)rect {
    if(self.frameImage&&!self.firstVisualMilliseconds)self.firstVisualMilliseconds=(now()-self.startedAt)*1000;
    [NSColor.blackColor setFill];NSRectFill(self.bounds);
    if(!self.metalPresenter.active){NSGraphicsContext.currentContext.imageInterpolation=NSImageInterpolationNone;[self.frameImage drawInRect:self.frameRect fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1 respectFlipped:YES hints:nil];}
}
- (void)dealloc {[_engine quit];[_watchdog invalidate];[[NSDistributedNotificationCenter defaultCenter] removeObserver:self];[[RCAmbience shared] removeOwner:self];}
@end
