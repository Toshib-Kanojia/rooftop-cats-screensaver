#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
// Experimental GPU display compositor; scene simulation and rasterization stay on CPU.
@interface RCMetalPresenter : NSObject
@property (nonatomic,readonly) BOOL active;
- (instancetype)initWithParent:(CALayer *)parent;
- (BOOL)present:(CGImageRef)image inRect:(NSRect)rect bounds:(NSRect)bounds scale:(CGFloat)scale;
- (void)detach;
@end
