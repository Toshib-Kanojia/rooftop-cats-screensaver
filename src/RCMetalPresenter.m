#import "RCMetalPresenter.h"
#import <Metal/Metal.h>
@interface RCMetalPresenter ()
@property (nonatomic,strong) CAMetalLayer *layer;
@property (nonatomic,strong) id<MTLDevice> device;
@property (nonatomic,strong) id<MTLCommandQueue> queue;
@property (nonatomic,strong) id<MTLRenderPipelineState> pipeline;
@property (nonatomic,strong) id<MTLTexture> texture;
@property (nonatomic) BOOL active, pending;
@property (nonatomic) NSTimeInterval pendingSince;
@property (nonatomic,strong) dispatch_queue_t displayQueue;
@end
@implementation RCMetalPresenter
- (instancetype)initWithParent:(CALayer *)parent {
 if(!(self=[super init]))return nil;self.displayQueue=dispatch_queue_create("com.toshib.rooftopcats.metal",DISPATCH_QUEUE_SERIAL);self.device=MTLCreateSystemDefaultDevice();if(!self.device)return self;
 NSString *shader=@"#include <metal_stdlib>\nusing namespace metal;struct V{float4 p[[position]];float2 uv;};vertex V vertexMain(uint i[[vertex_id]]){float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};V o;o.p=float4(p[i],0,1);o.uv=float2((p[i].x+1)*.5,(1-p[i].y)*.5);return o;}fragment float4 fragmentMain(V in[[stage_in]],texture2d<float> t[[texture(0)]]){constexpr sampler s(coord::normalized,filter::nearest,address::clamp_to_edge);return t.sample(s,in.uv);}";
 NSError *error=nil;id<MTLLibrary> library=[self.device newLibraryWithSource:shader options:nil error:&error];if(!library)return self;
 MTLRenderPipelineDescriptor *desc=[MTLRenderPipelineDescriptor new];desc.vertexFunction=[library newFunctionWithName:@"vertexMain"];desc.fragmentFunction=[library newFunctionWithName:@"fragmentMain"];desc.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
 self.pipeline=[self.device newRenderPipelineStateWithDescriptor:desc error:&error];self.queue=[self.device newCommandQueue];if(!self.pipeline||!self.queue)return self;
 self.layer=[CAMetalLayer layer];self.layer.device=self.device;self.layer.pixelFormat=MTLPixelFormatBGRA8Unorm;self.layer.framebufferOnly=YES;self.layer.maximumDrawableCount=2;self.layer.allowsNextDrawableTimeout=YES;self.layer.opaque=YES;[parent addSublayer:self.layer];return self;
}
- (BOOL)present:(CGImageRef)image inRect:(NSRect)rect bounds:(NSRect)bounds scale:(CGFloat)scale {
 if(!self.pipeline)return NO;
 if(self.pending){if(NSProcessInfo.processInfo.systemUptime-self.pendingSince>2){self.active=NO;self.layer.hidden=YES;}return self.active;}
 self.pending=YES;self.pendingSince=NSProcessInfo.processInfo.systemUptime;
 [CATransaction begin];[CATransaction setDisableActions:YES];self.layer.frame=bounds;self.layer.contentsScale=scale;self.layer.drawableSize=CGSizeMake(bounds.size.width*scale,bounds.size.height*scale);[CATransaction commit];
 CGImageRetain(image);
 dispatch_async(self.displayQueue, ^{@autoreleasepool{
  BOOL ok=[self renderImage:image rect:rect scale:scale];CGImageRelease(image);
  dispatch_async(dispatch_get_main_queue(), ^{self.pending=NO;self.active=ok&&self.layer.superlayer!=nil;self.layer.hidden=!self.active;});
 }});return self.active;
}
- (BOOL)renderImage:(CGImageRef)image rect:(NSRect)rect scale:(CGFloat)scale {
 NSUInteger width=CGImageGetWidth(image),height=CGImageGetHeight(image);
 if(self.texture.width!=width||self.texture.height!=height){MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:width height:height mipmapped:NO];d.usage=MTLTextureUsageShaderRead;d.storageMode=MTLStorageModeShared;self.texture=[self.device newTextureWithDescriptor:d];}
 if(!self.texture)return NO;CFDataRef bytes=CGDataProviderCopyData(CGImageGetDataProvider(image));if(!bytes)return NO;
 [self.texture replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0 withBytes:CFDataGetBytePtr(bytes) bytesPerRow:CGImageGetBytesPerRow(image)];CFRelease(bytes);
 id<CAMetalDrawable> drawable=[self.layer nextDrawable];if(!drawable)return NO;
 MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=drawable.texture;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);
 id<MTLCommandBuffer> buffer=[self.queue commandBuffer];id<MTLRenderCommandEncoder> enc=[buffer renderCommandEncoderWithDescriptor:pass];[enc setRenderPipelineState:self.pipeline];[enc setViewport:(MTLViewport){rect.origin.x*scale,rect.origin.y*scale,rect.size.width*scale,rect.size.height*scale,0,1}];[enc setFragmentTexture:self.texture atIndex:0];[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[enc endEncoding];[buffer presentDrawable:drawable];[buffer commit];[buffer waitUntilCompleted];return buffer.status==MTLCommandBufferStatusCompleted;
}
- (void)detach {[self.layer removeFromSuperlayer];self.active=NO;}
- (void)dealloc {[self.layer removeFromSuperlayer];}
@end
