#import <Foundation/Foundation.h>
FOUNDATION_EXPORT NSDictionary *RCDefaultOptions(void);
FOUNDATION_EXPORT NSDictionary *RCNormalizeOptions(id options);
FOUNDATION_EXPORT NSURL *RCDataDirectory(void);
FOUNDATION_EXPORT NSString *RCCacheKey(NSDictionary *options, NSInteger timeMode);
FOUNDATION_EXPORT NSArray *RCBuiltInFavorites(void);
// How many scene pixels per world unit to draw for a display: 3 (1920x1080), 4 (2560x1440) or 5 (3200x1800).
// Above 3 only where the scene's script runs fast (the engine process sets RCAllowHighDetail).
FOUNDATION_EXPORT BOOL RCAllowHighDetail;
FOUNDATION_EXPORT NSInteger RCRenderScaleFor(NSSize viewportPoints, CGFloat backingScale, NSDictionary *options);
