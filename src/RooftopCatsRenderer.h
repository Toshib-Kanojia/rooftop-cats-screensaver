#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

typedef NS_ENUM(NSInteger, RooftopCatsTimeMode) {
    RooftopCatsTimeModeCurrent = 0,
    RooftopCatsTimeModeDay = 1,
    RooftopCatsTimeModeNight = 2,
    RooftopCatsTimeModeSunrise = 3, RooftopCatsTimeModeSunset = 4,
    RooftopCatsTimeModeCustom = 5, RooftopCatsTimeModeCycle = 6,
};
FOUNDATION_EXPORT RooftopCatsTimeMode RooftopCatsValidTimeMode(NSInteger mode);
@class RCMetalScene;

// Call all methods on an instance from the same serial rendering queue.
@interface RooftopCatsRenderer : NSObject
@property(nonatomic,readonly) RCMetalScene *metalScene;
@property (nonatomic, readonly) NSRect presentationRect;
@property (nonatomic, readonly) NSTimeInterval elapsedMilliseconds;
@property (nonatomic, readonly) NSDictionary *diagnostics;
- (instancetype)initWithHTMLURL:(NSURL *)htmlURL shimURL:(NSURL *)shimURL
                  viewportSize:(NSSize)size scale:(CGFloat)scale error:(NSError **)error;
- (instancetype)initWithHTMLURL:(NSURL *)htmlURL shimURL:(NSURL *)shimURL
                  viewportSize:(NSSize)size scale:(CGFloat)scale
                      timeMode:(RooftopCatsTimeMode)mode error:(NSError **)error;
- (instancetype)initWithHTMLURL:(NSURL *)htmlURL shimURL:(NSURL *)shimURL viewportSize:(NSSize)size scale:(CGFloat)scale timeMode:(RooftopCatsTimeMode)mode options:(NSDictionary *)options savedState:(NSDictionary *)state error:(NSError **)error;
- (BOOL)configureWithOptions:(NSDictionary *)options error:(NSError **)error;
@property (nonatomic, readonly) NSDictionary *stateSnapshot;
@property (nonatomic, readonly) NSDictionary *status;
- (BOOL)setTimeMode:(RooftopCatsTimeMode)mode error:(NSError **)error;
- (void)setViewportSize:(NSSize)size scale:(CGFloat)scale;
- (BOOL)renderAtTime:(NSTimeInterval)milliseconds error:(NSError **)error;
- (CGImageRef)copyFrameWithError:(NSError **)error CF_RETURNS_RETAINED;
@end
