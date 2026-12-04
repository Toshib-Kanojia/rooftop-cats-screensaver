#import <Foundation/Foundation.h>
#import "RooftopCatsRenderer.h"
@class RCMetalScene;
// The screensaver's handle on its engine process (see RCEngineMain.m). All callbacks arrive on the main queue.
@interface RCEngineClient : NSObject
@property(nonatomic,readonly) RCMetalScene *scene;          // shows the engine's newest frame; nil until ready
@property(nonatomic,readonly) NSRect presentationRect;
@property(nonatomic,readonly) BOOL ready, failed;
@property(nonatomic,readonly,copy) NSDictionary *status;    // the scene's latest status, about once a second
@property(nonatomic,readonly) double fps, renderMilliseconds, startupMilliseconds;
@property(nonatomic,readonly,copy) NSString *lastError;
@property(nonatomic,copy) void (^onReady)(RCEngineClient *engine);
@property(nonatomic,copy) void (^onStatus)(RCEngineClient *engine);
@property(nonatomic,copy) void (^onFailure)(RCEngineClient *engine);
+ (BOOL)available;                                          // the helper is in the bundle and has not failed in this process
+ (void)markUnavailable;
- (instancetype)initWithResources:(NSString *)resources size:(NSSize)size scale:(CGFloat)scale timeMode:(RooftopCatsTimeMode)mode options:(NSDictionary *)options saveOptions:(NSDictionary *)saveOptions;
- (void)setOptions:(NSDictionary *)options timeMode:(RooftopCatsTimeMode)mode;
- (void)setViewportSize:(NSSize)size scale:(CGFloat)scale;
- (void)setFramesPerSecond:(double)fps;
- (void)pause;
- (void)resume;
- (void)quit;
@end
