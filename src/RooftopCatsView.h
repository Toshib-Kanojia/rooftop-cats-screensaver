#import <ScreenSaver/ScreenSaver.h>
#import "RooftopCatsRenderer.h"
@class RCAmbience, RCMetalPresenter;
@class RCMetalCanvas;
@interface RooftopCatsView : ScreenSaverView
@property (nonatomic, strong) dispatch_queue_t renderQueue;
@property (nonatomic, strong) RooftopCatsRenderer *renderer;
@property (nonatomic, strong) NSImage *frameImage;
@property (nonatomic) NSRect frameRect;
@property (nonatomic) BOOL sceneLoaded, sceneReady, framePending;
@property (nonatomic) NSUInteger sceneGeneration, displayedFrames, recoveries;
@property (nonatomic, copy) NSString *lastRenderError;
@property (nonatomic, strong) NSUserDefaults *preferences;
@property (nonatomic) RooftopCatsTimeMode configuredTimeMode, renderedTimeMode;
@property (nonatomic, copy) NSDictionary *options, *sceneStatus;
@property (nonatomic) NSTimeInterval pendingSince, startedAt, lastStatusAt, lastSaveAt, lastPowerAt, renderMilliseconds, measuredFPS;
@property (nonatomic) NSUInteger sampledFrames;
@property (nonatomic) NSTimeInterval firstVisualMilliseconds, firstLiveMilliseconds;
@property (nonatomic, strong) NSTimer *watchdog;
@property (nonatomic, strong) RCMetalPresenter *metalPresenter;
@property (nonatomic,strong) RCMetalCanvas *metalCanvas;
- (void)settingsDidChange:(NSNotification *)notification;
- (NSDictionary *)diagnosticReport;
- (void)requestFrame;
- (void)reloadScene;
@end
@interface RooftopCatsView (Settings)
- (void)closeSettingsWithResponse:(NSModalResponse)response;
@end
