#import <Cocoa/Cocoa.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <MetalKit/MetalKit.h>
#import "RCEngineProtocol.h"
// Starts compiling the shared Metal pipelines in the background (once per process). Safe to call repeatedly.
FOUNDATION_EXPORT void RCPrepareMetalPipelines(NSURL *shaderURL);
@interface RCMetalScene : NSObject
@property(nonatomic,readonly) id<MTLDevice> device;
@property(nonatomic,readonly) NSUInteger frames;
@property(nonatomic,readonly) NSDictionary *diagnostics;
- (instancetype)initWithShaderURL:(NSURL *)url error:(NSError **)error;
- (void)installInContext:(JSContext *)context;
- (BOOL)presentInView:(MTKView *)view rect:(NSRect)rect presented:(void (^)(double))presented;
- (BOOL)waitForGPU:(NSError **)error;
- (CGImageRef)copyFrameWithError:(NSError **)error CF_RETURNS_RETAINED;
// Engine side: after the scene is set up, also copy every finished frame into the shared ring of frames.
- (BOOL)exportFramesTo:(void *)base header:(RCEngineHeader *)header;
@property(nonatomic,readonly) NSUInteger width, height;
// Screensaver side: a scene that only shows the frames an engine process writes into the shared ring.
- (instancetype)initRemoteWithShaderURL:(NSURL *)url header:(RCEngineHeader *)header error:(NSError **)error;
@end

@interface RCMetalCanvas : MTKView<MTKViewDelegate>
@property(nonatomic,strong) RCMetalScene *scene;
@property(nonatomic) NSRect sceneRect;
@property(atomic) NSUInteger presentedFrames;
@property(nonatomic,readonly) NSDictionary *presentationDiagnostics;
@end
