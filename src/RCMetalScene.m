#import "RCMetalScene.h"
#import <simd/simd.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/mman.h>

typedef struct { float values[32]; simd_float4 palette[56]; } RCUniforms;
typedef struct { float x,y,w,h,opacity,u0,u1,pad,width,height,pad2,pad3; } RCCloudUniforms;
typedef struct { __unsafe_unretained id<MTLTexture> texture; NSUInteger x,y,w,h,offset,stride; } RCUpload;
static const void *arrayBytes(JSValue *value,size_t expected){
    JSContext *ctx=value.context;JSValueRef exception=NULL;
    JSObjectRef object=JSValueToObject(ctx.JSGlobalContextRef,value.JSValueRef,&exception);
    if(!object||exception)return NULL;
    size_t length=JSObjectGetTypedArrayByteLength(ctx.JSGlobalContextRef,object,&exception);
    if(exception||length<expected)return NULL;
    return JSObjectGetTypedArrayBytesPtr(ctx.JSGlobalContextRef,object,&exception);
}
@interface RCMetalScene ()
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) id<MTLCommandQueue> queue;
@property(nonatomic,strong) id<MTLComputePipelineState> compositor;
@property(nonatomic,strong) id<MTLRenderPipelineState> cloudPipeline,presentPipeline;
@property(nonatomic) NSUInteger width,height,frames,uploadedBytes,uploadCalls;
@property(atomic) double gpuMilliseconds;
@property(atomic,copy) NSString *lastError;
@property(nonatomic) double setupMilliseconds;
@property(nonatomic) BOOL pipelinesFromArchive;
@end
// One set of compiled pipelines per process, shared by every scene (gallery thumbnail, preview, each display).
// Compiling starts as soon as the screensaver loads. The GPU binaries are kept in a Metal binary archive in
// Caches, so later launches skip the slow GPU compile; a missing or stale archive is simply rebuilt.
@interface RCMetalPipelines : NSObject
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) id<MTLComputePipelineState> compositor;
@property(nonatomic,strong) id<MTLRenderPipelineState> cloud,present;
@property(nonatomic,copy) NSString *error;
@property(nonatomic) double milliseconds;
@property(nonatomic) BOOL fromArchive;
@end
@implementation RCMetalPipelines
@end
static dispatch_group_t gPipelineGroup;
static RCMetalPipelines *gPipelines;
static RCMetalPipelines *RCBuildPipelines(NSURL *url) {
    RCMetalPipelines *r=[RCMetalPipelines new];NSTimeInterval t0=NSProcessInfo.processInfo.systemUptime;
    r.device=MTLCreateSystemDefaultDevice();if(!r.device){r.error=@"No Metal device";return r;}
    NSError *e=nil;NSString *source=url?[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&e]:nil;
    if(!source){r.error=e.localizedDescription?:@"The Metal shader is missing";return r;}
    MTLCompileOptions *options=[MTLCompileOptions new];
    if(@available(macOS 15.0,*))options.mathMode=MTLMathModeSafe;
    else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        options.fastMathEnabled=NO;
#pragma clang diagnostic pop
    }
    id<MTLLibrary> library=[r.device newLibraryWithSource:source options:options error:&e];if(!library){r.error=e.localizedDescription;return r;}
    // the archive name ties it to this shader, this GPU and this macOS build
    NSString *tagSource=[NSString stringWithFormat:@"%@|%@|%@",source,r.device.name,NSProcessInfo.processInfo.operatingSystemVersionString];
    NSURL *caches=[[NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"com.toshib.rooftopcats" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:caches withIntermediateDirectories:YES attributes:nil error:NULL];
    NSData *tagBytes=[tagSource dataUsingEncoding:NSUTF8StringEncoding];unsigned char tag[CC_SHA256_DIGEST_LENGTH];CC_SHA256(tagBytes.bytes,(CC_LONG)tagBytes.length,tag);
    NSURL *archiveURL=[caches URLByAppendingPathComponent:[NSString stringWithFormat:@"pipelines-%02x%02x%02x%02x%02x%02x%02x%02x.binarchive",tag[0],tag[1],tag[2],tag[3],tag[4],tag[5],tag[6],tag[7]]];
    BOOL existed=[NSFileManager.defaultManager fileExistsAtPath:archiveURL.path];
    MTLBinaryArchiveDescriptor *ad=[MTLBinaryArchiveDescriptor new];if(existed)ad.url=archiveURL;
    id<MTLBinaryArchive> archive=[r.device newBinaryArchiveWithDescriptor:ad error:NULL];
    if(!archive&&existed){ad.url=nil;existed=NO;archive=[r.device newBinaryArchiveWithDescriptor:ad error:NULL];}   // unreadable archive: start fresh
    NSArray *archives=archive?@[archive]:@[];
    MTLComputePipelineDescriptor *cd=[MTLComputePipelineDescriptor new];cd.computeFunction=[library newFunctionWithName:@"compose"];cd.binaryArchives=archives;
    r.compositor=[r.device newComputePipelineStateWithDescriptor:cd options:MTLPipelineOptionNone reflection:nil error:&e];if(!r.compositor){r.error=e.localizedDescription;return r;}
    MTLRenderPipelineDescriptor *p=[MTLRenderPipelineDescriptor new];
    p.vertexFunction=[library newFunctionWithName:@"cloudVertex"];p.fragmentFunction=[library newFunctionWithName:@"cloudFragment"];
    p.colorAttachments[0].pixelFormat=MTLPixelFormatRGBA8Unorm;p.colorAttachments[0].blendingEnabled=YES;
    p.colorAttachments[0].sourceRGBBlendFactor=MTLBlendFactorSourceAlpha;p.colorAttachments[0].destinationRGBBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    p.colorAttachments[0].sourceAlphaBlendFactor=MTLBlendFactorOne;p.colorAttachments[0].destinationAlphaBlendFactor=MTLBlendFactorOneMinusSourceAlpha;
    p.binaryArchives=archives;
    r.cloud=[r.device newRenderPipelineStateWithDescriptor:p error:&e];if(!r.cloud){r.error=e.localizedDescription;return r;}
    MTLRenderPipelineDescriptor *q=[MTLRenderPipelineDescriptor new];q.vertexFunction=[library newFunctionWithName:@"presentVertex"];q.fragmentFunction=[library newFunctionWithName:@"presentFragment"];
    q.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;q.binaryArchives=archives;
    r.present=[r.device newRenderPipelineStateWithDescriptor:q error:&e];if(!r.present){r.error=e.localizedDescription;return r;}
    if(archive&&!existed){   // first launch with this shader/GPU/macOS: keep the GPU binaries for next time
        [archive addComputePipelineFunctionsWithDescriptor:cd error:NULL];
        [archive addRenderPipelineFunctionsWithDescriptor:p error:NULL];
        [archive addRenderPipelineFunctionsWithDescriptor:q error:NULL];
        [archive serializeToURL:archiveURL error:NULL];
    }
    r.fromArchive=existed;r.milliseconds=(NSProcessInfo.processInfo.systemUptime-t0)*1000;return r;
}
void RCPrepareMetalPipelines(NSURL *shaderURL) {
    static dispatch_once_t once;
    dispatch_once(&once,^{
        gPipelineGroup=dispatch_group_create();
        dispatch_group_async(gPipelineGroup,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{@autoreleasepool{gPipelines=RCBuildPipelines(shaderURL);}});
    });
}
@implementation RCMetalScene {
    double _depthNear,_depthFar;
    RCUniforms _uniforms;
    NSMutableArray<id<MTLTexture>> *_textures;
    NSMutableDictionary<NSNumber *,id<MTLTexture>> *_cloudTextures;
    NSMutableDictionary<NSNumber *,NSMutableData *> *_previousTiles;
    id<MTLBuffer> _staging[3];dispatch_semaphore_t _inFlight;
    RCUpload _uploads[512];NSUInteger _uploadCount,_stagingUsed,_slot;
    BOOL _slotActive;
    RCEngineHeader *_export;id<MTLBuffer> _exportBuffers[RC_ENGINE_SLOTS];int32_t _lastWrite;   // engine: where finished frames go
    RCEngineHeader *_remote;id<MTLTexture> _remoteTextures[RC_ENGINE_SLOTS];id<MTLBuffer> _remoteRing;   // screensaver: frames from the engine
}
- (NSUInteger)frames { return _remote ? (NSUInteger)atomic_load(&_remote->sequence) : _frames; }
- (BOOL)exportFramesTo:(void *)base header:(RCEngineHeader *)header {
    if(!self.width||header->width!=self.width||header->height!=self.height)return NO;
    for(NSUInteger i=0;i<RC_ENGINE_SLOTS;i++){
        _exportBuffers[i]=[self.device newBufferWithBytesNoCopy:(UInt8 *)base+header->slotOffset+i*header->slotBytes length:header->slotBytes options:MTLResourceStorageModeShared deallocator:nil];
        if(!_exportBuffers[i])return NO;
    }
    _lastWrite=-1;_export=header;return YES;
}
- (instancetype)initRemoteWithShaderURL:(NSURL *)url header:(RCEngineHeader *)header error:(NSError **)error {
    if(!(self=[self initWithShaderURL:url error:error]))return nil;
    if(header->magic!=RC_ENGINE_MAGIC||!header->width||!header->height){if(error)*error=[NSError errorWithDomain:@"RooftopMetal" code:3 userInfo:@{NSLocalizedDescriptionKey:@"The engine's frame ring is not valid"}];return nil;}
    self.width=header->width;self.height=header->height;
    size_t total=header->slotOffset+(size_t)RC_ENGINE_SLOTS*header->slotBytes;
    _remoteRing=[self.device newBufferWithBytesNoCopy:header length:total options:MTLResourceStorageModeShared deallocator:^(void *pointer,NSUInteger length){munmap(pointer,length);}];   // the mapping goes when the last texture over it does
    if(!_remoteRing){if(error)*error=[NSError errorWithDomain:@"RooftopMetal" code:4 userInfo:@{NSLocalizedDescriptionKey:@"Could not map the engine's frames"}];return nil;}
    for(NSUInteger i=0;i<RC_ENGINE_SLOTS;i++){
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:header->width height:header->height mipmapped:NO];
        d.usage=MTLTextureUsageShaderRead;d.storageMode=MTLStorageModeShared;
        _remoteTextures[i]=[_remoteRing newTextureWithDescriptor:d offset:header->slotOffset+i*header->slotBytes bytesPerRow:header->stride];   // reads the shared frame in place, no copy
        if(!_remoteTextures[i]){if(error)*error=[NSError errorWithDomain:@"RooftopMetal" code:4 userInfo:@{NSLocalizedDescriptionKey:@"Could not map the engine's frames"}];return nil;}
    }
    _remote=header;return self;
}
- (instancetype)initWithShaderURL:(NSURL *)url error:(NSError **)error {
    if(!(self=[super init]))return nil;
    RCPrepareMetalPipelines(url);
    dispatch_group_wait(gPipelineGroup,DISPATCH_TIME_FOREVER);
    RCMetalPipelines *shared=gPipelines;
    if(!shared||shared.error){if(error)*error=[NSError errorWithDomain:@"RooftopMetal" code:2 userInfo:@{NSLocalizedDescriptionKey:shared.error?:@"Metal is unavailable"}];return nil;}
    _device=shared.device;_compositor=shared.compositor;_cloudPipeline=shared.cloud;_presentPipeline=shared.present;
    _setupMilliseconds=shared.milliseconds;_pipelinesFromArchive=shared.fromArchive;
    _queue=[_device newCommandQueue];_queue.label=@"Rooftop Cats ordered GPU queue";
    _cloudTextures=[NSMutableDictionary dictionary];_previousTiles=[NSMutableDictionary dictionary];_inFlight=dispatch_semaphore_create(0);for(int i=0;i<3;i++)dispatch_semaphore_signal(_inFlight);return self;   // counted up from zero: a scene dropped mid-frame can be freed safely
}
- (void)queueUpload:(id<MTLTexture>)texture x:(NSUInteger)x y:(NSUInteger)y width:(NSUInteger)w height:(NSUInteger)h bytes:(const void *)bytes stride:(NSUInteger)sourceStride {
    if(!_slotActive){dispatch_semaphore_wait(_inFlight,DISPATCH_TIME_FOREVER);_slot=self.frames%3;_stagingUsed=0;_uploadCount=0;_slotActive=YES;}
    NSUInteger stride=((w*4+255)/256)*256,size=stride*h,offset=(_stagingUsed+255)&~255UL;
    if(!_staging[_slot]||_staging[_slot].length<offset+size){
        id<MTLBuffer> next=[self.device newBufferWithLength:MAX(32*1024*1024,(offset+size)*2) options:MTLResourceStorageModeShared];
        if(_stagingUsed)memcpy(next.contents,_staging[_slot].contents,_stagingUsed);_staging[_slot]=next;
    }
    UInt8 *dst=(UInt8 *)_staging[_slot].contents+offset;
    for(NSUInteger row=0;row<h;row++)memcpy(dst+row*stride,(const UInt8 *)bytes+row*sourceStride,w*4);
    NSAssert(_uploadCount<512,@"Bounded scene upload count");
    _uploads[_uploadCount++]=(RCUpload){texture,x,y,w,h,offset,stride};_stagingUsed=offset+size;
}
- (id<MTLTexture>)textureWidth:(NSUInteger)w height:(NSUInteger)h target:(BOOL)target {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:w height:h mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead|(target?(MTLTextureUsageRenderTarget|MTLTextureUsageShaderWrite):0);
    d.storageMode=target?MTLStorageModePrivate:(self.device.hasUnifiedMemory?MTLStorageModeShared:MTLStorageModeManaged);
    return [self.device newTextureWithDescriptor:d];
}
- (BOOL)allocateWidth:(NSUInteger)w height:(NSUInteger)h palette:(JSValue *)palette {
    if(!w||!h||w>4096||h>4096)return NO;
    self.width=w;self.height=h;_textures=[NSMutableArray array];
    for(NSUInteger i=0;i<14;i++){
        id<MTLTexture> texture=[self textureWidth:i==9?256:w height:i==9?1:h target:i==7||i==8||i==9||i>=11];
        if(!texture)return NO;texture.label=[NSString stringWithFormat:@"Rooftop scene texture %lu",(unsigned long)i];[_textures addObject:texture];
    }
    const void *colors=arrayBytes(palette,sizeof(_uniforms.palette));if(!colors)return NO;memcpy(_uniforms.palette,colors,sizeof(_uniforms.palette));
    NSMutableData *zero=[NSMutableData dataWithLength:w*h*4];
    for(NSNumber *i in @[@7,@8,@11])[self queueUpload:_textures[i.unsignedIntegerValue] x:0 y:0 width:w height:h bytes:zero.bytes stride:w*4];
    return YES;
}
- (BOOL)setupWidth:(NSUInteger)w height:(NSUInteger)h arrays:(JSValue *)arrays palette:(JSValue *)palette {
    if(![self allocateWidth:w height:h palette:palette])return NO;
    const NSUInteger indices[]={0,1,2,3,4,5,6,10};
    for(NSUInteger i=0;i<8;i++){
        const void *bytes=arrayBytes(arrays[i],w*h*4);if(!bytes)return NO;
        [_textures[indices[i]] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:bytes bytesPerRow:w*4];
    }return YES;
}
- (BOOL)setupRawWidth:(NSUInteger)w height:(NSUInteger)h arrays:(JSValue *)arrays palette:(JSValue *)palette near:(double)near far:(double)far {
    double start=NSProcessInfo.processInfo.systemUptime;
    if(!(far>near)||![self allocateWidth:w height:h palette:palette])return NO;
    _depthNear=near;_depthFar=far;
    NSUInteger n=w*h;
    for(NSUInteger i=0;i<3;i++){
        const void *bytes=arrayBytes(arrays[i],n*4);if(!bytes)return NO;
        [_textures[i] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:bytes bytesPerRow:w*4];
    }
    NSMutableData *infoData=[NSMutableData dataWithLength:n*4],*info2Data=[NSMutableData dataWithLength:n*4];
    UInt8 *info=infoData.mutableBytes,*info2=info2Data.mutableBytes;
    // Consume each borrowed JavaScriptCore pointer completely before the next
    // JS API call. Double arithmetic preserves JavaScript rounding exactly.
#define RC_LOAD(TYPE,INDEX) const TYPE *a=arrayBytes(arrays[INDEX],n*sizeof(TYPE));if(!a)return NO
    {RC_LOAD(float,3);for(NSUInteger i=0;i<n;i++)info[i*4]=(UInt8)MIN(255,floor((double)a[i]*255+.5));}
    {RC_LOAD(float,4);for(NSUInteger i=0;i<n;i++){BOOL empty=a[i]==-INFINITY;info[i*4+1]=empty;info2[i*4+3]=empty?0:(UInt8)(floor(fmin(1,fmax(0,((double)a[i]-near)/(far-near)))*254+.5)+1);}}
    {RC_LOAD(UInt8,5);for(NSUInteger i=0;i<n;i++)if(a[i])info[i*4+1]|=2;}
    {RC_LOAD(UInt8,6);for(NSUInteger i=0;i<n;i++)if(a[i])info[i*4+1]|=a[i]==2?20:4;}   // 16: street level
    {RC_LOAD(float,7);for(NSUInteger i=0;i<n;i++)info[i*4+2]=a[i]<1.5?(UInt8)floor(fmin(1,fmax(0,(double)a[i]))*254+.5):255;}
    {RC_LOAD(UInt8,8);for(NSUInteger i=0;i<n;i++)info[i*4+3]=a[i];}
    {RC_LOAD(int16_t,9);for(NSUInteger i=0;i<n;i++)if(a[i]>=0){info[i*4+1]|=8;info[i*4+3]=(UInt8)(a[i]+1);}}
    {RC_LOAD(float,10);for(NSUInteger i=0;i<n;i++)info2[i*4]=(UInt8)MIN(255,floor((double)a[i]*255+.5));}
    {RC_LOAD(UInt8,11);for(NSUInteger i=0;i<n;i++)info2[i*4+1]=a[i]?0:255;}
    {RC_LOAD(float,12);for(NSUInteger i=0;i<n;i++)if(info2[i*4+1]!=255)info2[i*4+1]=(UInt8)floor((double)a[i]*254+.5);}
    {RC_LOAD(float,13);for(NSUInteger i=0;i<n;i++)info2[i*4+2]=(UInt8)floor((double)a[i]*250+.5);}
    {RC_LOAD(uint16_t,14);for(NSUInteger i=0;i<n;i++)if(info2[i*4+1]!=255&&!(info[i*4+1]&4)&&a[i]%3==1)info2[i*4+2]=255;}
    [_textures[3] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:info bytesPerRow:w*4];
    [_textures[10] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:info2 bytesPerRow:w*4];
    NSMutableData *layers=[NSMutableData dataWithLength:n],*pixels=[NSMutableData dataWithLength:n*4];
    UInt8 *selected=layers.mutableBytes;uint32_t *out=pixels.mutableBytes;
    for(NSUInteger layer=0;layer<3;layer++){
        RC_LOAD(uint32_t,15+layer);for(NSUInteger i=0;i<n;i++)if(a[i]){selected[i]=layer+1;out[i]=a[i];}
    }
    [_textures[4] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:out bytesPerRow:w*4];
    for(NSUInteger mode=0;mode<2;mode++){
        memset(out,0,n*4);
        for(NSUInteger layer=0;layer<3;layer++){
            RC_LOAD(uint32_t,18+mode*3+layer);for(NSUInteger i=0;i<n;i++)if(selected[i]==layer+1)out[i]=a[i];
        }
        [_textures[5+mode] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:out bytesPerRow:w*4];
    }
#undef RC_LOAD
    self.setupMilliseconds=(NSProcessInfo.processInfo.systemUptime-start)*1000;return YES;
}
// Repack and upload one rectangle of the static layer after the scene changed it (swaying plants). Uses the same
// packing as setupRaw; each borrowed JavaScriptCore buffer is consumed before the next JS call.
- (BOOL)updateStaticX:(NSUInteger)x0 y:(NSUInteger)y0 width:(NSUInteger)rw height:(NSUInteger)rh arrays:(JSValue *)arrays {
    const NSUInteger w=self.width,h=self.height,n=w*h;
    if(!w||x0>=w||y0>=h||!rw||!rh)return NO;
    rw=MIN(rw,w-x0);rh=MIN(rh,h-y0);
    const double near=_depthNear,far=_depthFar;
    for(NSUInteger t=0;t<3;t++){const UInt8 *b=arrayBytes(arrays[t],n*4);if(!b)return NO;[self queueUpload:_textures[t] x:x0 y:y0 width:rw height:rh bytes:b+(y0*w+x0)*4 stride:w*4];}
    NSMutableData *infoData=[NSMutableData dataWithLength:rw*rh*4],*info2Data=[NSMutableData dataWithLength:rw*rh*4];
    UInt8 *info=infoData.mutableBytes,*info2=info2Data.mutableBytes;
#define RC_RECT(TYPE,INDEX) const TYPE *a=arrayBytes(arrays[INDEX],n*sizeof(TYPE));if(!a)return NO;for(NSUInteger yy=0;yy<rh;yy++)for(NSUInteger xx=0;xx<rw;xx++){const NSUInteger i=(y0+yy)*w+x0+xx,o=(yy*rw+xx)*4;(void)i;(void)o;
#define RC_END }
    {RC_RECT(float,3) info[o]=(UInt8)MIN(255,floor((double)a[i]*255+.5)); RC_END}
    {RC_RECT(float,4) BOOL empty=a[i]==-INFINITY;info[o+1]=empty;info2[o+3]=empty?0:(UInt8)(floor(fmin(1,fmax(0,((double)a[i]-near)/(far-near)))*254+.5)+1); RC_END}
    {RC_RECT(UInt8,5) if(a[i])info[o+1]|=2; RC_END}
    {RC_RECT(UInt8,6) if(a[i])info[o+1]|=a[i]==2?20:4; RC_END}
    {RC_RECT(float,7) info[o+2]=a[i]<1.5?(UInt8)floor(fmin(1,fmax(0,(double)a[i]))*254+.5):255; RC_END}
    {RC_RECT(UInt8,8) info[o+3]=a[i]; RC_END}
    {RC_RECT(int16_t,9) if(a[i]>=0){info[o+1]|=8;info[o+3]=(UInt8)(a[i]+1);} RC_END}
    {RC_RECT(float,10) info2[o]=(UInt8)MIN(255,floor((double)a[i]*255+.5)); RC_END}
    {RC_RECT(UInt8,11) info2[o+1]=a[i]?0:255; RC_END}
    {RC_RECT(float,12) if(info2[o+1]!=255)info2[o+1]=(UInt8)floor((double)a[i]*254+.5); RC_END}
    {RC_RECT(float,13) info2[o+2]=(UInt8)floor((double)a[i]*250+.5); RC_END}
    {RC_RECT(uint16_t,14) if(info2[o+1]!=255&&!(info[o+1]&4)&&a[i]%3==1)info2[o+2]=255; RC_END}
#undef RC_RECT
#undef RC_END
    [self queueUpload:_textures[3] x:x0 y:y0 width:rw height:rh bytes:info stride:rw*4];
    [self queueUpload:_textures[10] x:x0 y:y0 width:rw height:rh bytes:info2 stride:rw*4];
    self.uploadedBytes+=rw*rh*20;self.uploadCalls+=5;return YES;
}
- (BOOL)uploadLayer:(NSUInteger)index pixels:(JSValue *)pixels tiles:(JSValue *)tiles {
    if(index!=7&&index!=8&&index!=11)return NO;
    const NSUInteger tile=128,cols=(self.width+tile-1)/tile,rows=(self.height+tile-1)/tile;
    const UInt8 *flags=arrayBytes(tiles,cols*rows);if(!flags)return NO;
    // Copy flags before querying another JS value: JavaScriptCore owns buffers.
    NSData *current=[NSData dataWithBytes:flags length:cols*rows];flags=current.bytes;
    const UInt8 *bytes=arrayBytes(pixels,self.width*self.height*4);if(!bytes)return NO;
    NSMutableData *prior=_previousTiles[@(index)];if(!prior){prior=[NSMutableData dataWithLength:cols*rows];_previousTiles[@(index)]=prior;}
    const UInt8 *old=prior.bytes;
    for(NSUInteger row=0;row<rows;row++)for(NSUInteger col=0;col<cols;){
        if(!flags[row*cols+col]&&!old[row*cols+col]){col++;continue;}
        NSUInteger first=col++;while(col<cols&&(flags[row*cols+col]||old[row*cols+col]))col++;
        NSUInteger x=first*tile,y=row*tile,w=MIN(self.width,col*tile)-x,h=MIN(tile,self.height-y);
        [self queueUpload:_textures[index] x:x y:y width:w height:h bytes:bytes+(y*self.width+x)*4 stride:self.width*4];
        self.uploadedBytes+=w*h*4;self.uploadCalls++;
    }
    memcpy(prior.mutableBytes,flags,current.length);return YES;
}
- (BOOL)uploadCloud:(NSUInteger)index width:(NSUInteger)w height:(NSUInteger)h pixels:(JSValue *)pixels {
    if(index>34||!w||!h||w>4096||h>4096)return NO;
    const void *bytes=arrayBytes(pixels,w*h*4);if(!bytes)return NO;
    id<MTLTexture> texture=_cloudTextures[@(index)];
    if(!texture){texture=[self textureWidth:w height:h target:YES];_cloudTextures[@(index)]=texture;}
    if(!texture||texture.width!=w||texture.height!=h)return NO;
    [self queueUpload:texture x:0 y:0 width:w height:h bytes:bytes stride:w*4];self.uploadedBytes+=w*h*4;self.uploadCalls++;return YES;
}
- (BOOL)renderUniforms:(JSValue *)uniforms windows:(JSValue *)windows commands:(JSValue *)commands count:(NSUInteger)count {
    if(count>35)return NO;
    const void *values=arrayBytes(uniforms,sizeof(_uniforms.values));if(!values)return NO;memcpy(_uniforms.values,values,sizeof(_uniforms.values));
    const void *win=arrayBytes(windows,1024);if(!win)return NO;
    [self queueUpload:_textures[9] x:0 y:0 width:256 height:1 bytes:win stride:1024];
    const float *quads=arrayBytes(commands,count*8*sizeof(float));if(!quads)return NO;
    // No JS is called until all borrowed command values have been encoded.
    id<MTLCommandBuffer> buffer=[self.queue commandBuffer];buffer.label=@"Rooftop live scene composite";
    id<MTLBlitCommandEncoder> uploads=[buffer blitCommandEncoder];
    for(NSUInteger i=0;i<_uploadCount;i++){
        RCUpload u=_uploads[i];[uploads copyFromBuffer:_staging[_slot] sourceOffset:u.offset sourceBytesPerRow:u.stride sourceBytesPerImage:u.stride*u.h sourceSize:MTLSizeMake(u.w,u.h,1) toTexture:u.texture destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(u.x,u.y,0)];
    }
    [uploads endEncoding];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=_textures[12];pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
    id<MTLRenderCommandEncoder> draw=[buffer renderCommandEncoderWithDescriptor:pass];[draw setRenderPipelineState:self.cloudPipeline];
    for(NSUInteger i=0;i<count;i++){
        const float *v=quads+i*8;id<MTLTexture> image=_cloudTextures[@((NSUInteger)v[0])];if(!image)continue;
        RCCloudUniforms u={v[1],v[2],v[3],v[4],v[5],v[6],v[7],0,(float)self.width,(float)self.height,0,0};
        [draw setVertexBytes:&u length:sizeof(u) atIndex:0];[draw setFragmentBytes:&u length:sizeof(u) atIndex:0];[draw setFragmentTexture:image atIndex:0];
        [draw drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
    [draw endEncoding];
    id<MTLComputeCommandEncoder> compute=[buffer computeCommandEncoder];[compute setComputePipelineState:self.compositor];
    for(NSUInteger i=0;i<14;i++)[compute setTexture:_textures[i] atIndex:i];
    [compute setBytes:&_uniforms length:sizeof(_uniforms) atIndex:0];
    [compute dispatchThreads:MTLSizeMake(self.width,self.height,1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];[compute endEncoding];
    int32_t exportSlot=-1;RCEngineHeader *ring=_export;
    if(ring){                                                     // hand the finished frame to the screensaver: never into the slot it shows or the newest one
        int32_t latest=atomic_load(&ring->latest),reading=atomic_load(&ring->reading);
        for(int32_t k=1;k<=RC_ENGINE_SLOTS&&exportSlot<0;k++){int32_t s=(_lastWrite+k)%RC_ENGINE_SLOTS;if(s!=latest&&s!=reading)exportSlot=s;}
        if(exportSlot<0)exportSlot=(latest+1)%RC_ENGINE_SLOTS;
        _lastWrite=exportSlot;
        id<MTLBlitCommandEncoder> copy=[buffer blitCommandEncoder];
        [copy copyFromTexture:_textures[13] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(self.width,self.height,1) toBuffer:_exportBuffers[exportSlot] destinationOffset:0 destinationBytesPerRow:ring->stride destinationBytesPerImage:ring->stride*self.height];
        [copy endEncoding];
    }
    __weak RCMetalScene *weak=self;dispatch_semaphore_t flight=_inFlight;
    [buffer addCompletedHandler:^(id<MTLCommandBuffer> completed){
        RCMetalScene *scene=weak;scene.gpuMilliseconds=(completed.GPUEndTime-completed.GPUStartTime)*1000;
        if(completed.error)scene.lastError=completed.error.localizedDescription;
        else if(ring&&exportSlot>=0){atomic_store(&ring->latest,exportSlot);atomic_fetch_add(&ring->sequence,1);}
        dispatch_semaphore_signal(flight);
    }];
    [buffer commit];self.frames++;_slotActive=NO;return self.lastError.length==0;
}
- (void)installInContext:(JSContext *)context {
    __weak RCMetalScene *weak=self;
    context[@"nativeMetalAvailable"]=[JSValue valueWithBool:YES inContext:context];
    context[@"nativeMetalSetup"]=^BOOL(NSUInteger w,NSUInteger h,JSValue *arrays,JSValue *pal){return [weak setupWidth:w height:h arrays:arrays palette:pal];};
    context[@"nativeMetalSetupRaw"]=^BOOL(NSUInteger w,NSUInteger h,JSValue *arrays,JSValue *pal,double near,double far){return [weak setupRawWidth:w height:h arrays:arrays palette:pal near:near far:far];};
    context[@"nativeMetalStaticRegion"]=^BOOL(NSUInteger x,NSUInteger y,NSUInteger w,NSUInteger h,JSValue *arrays){return [weak updateStaticX:x y:y width:w height:h arrays:arrays];};
    context[@"nativeMetalLayer"]=^BOOL(NSUInteger index,JSValue *pixels,JSValue *tiles){return [weak uploadLayer:index pixels:pixels tiles:tiles];};
    context[@"nativeMetalCloudTexture"]=^BOOL(NSUInteger index,NSUInteger w,NSUInteger h,JSValue *pixels){return [weak uploadCloud:index width:w height:h pixels:pixels];};
    context[@"nativeMetalFrame"]=^BOOL(JSValue *u,JSValue *win,JSValue *quads,NSUInteger count){return [weak renderUniforms:u windows:win commands:quads count:count];};
}
- (BOOL)presentInView:(MTKView *)view rect:(NSRect)rect presented:(void (^)(double))presented {
    if(!self.frames)return NO;
    id<MTLTexture> source=_textures.count>13?_textures[13]:nil;
    if(_remote){int32_t s=atomic_load(&_remote->latest);if(s<0||s>=RC_ENGINE_SLOTS)return NO;atomic_store(&_remote->reading,s);source=_remoteTextures[s];}
    if(!source)return NO;
    id<CAMetalDrawable> drawable=view.currentDrawable;MTLRenderPassDescriptor *pass=view.currentRenderPassDescriptor;if(!drawable||!pass)return NO;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);
    id<MTLCommandBuffer> buffer=[self.queue commandBuffer];buffer.label=@"Rooftop 4K presentation";
    id<MTLRenderCommandEncoder> draw=[buffer renderCommandEncoderWithDescriptor:pass];[draw setRenderPipelineState:self.presentPipeline];
    double sx=view.drawableSize.width/MAX(1,view.bounds.size.width),sy=view.drawableSize.height/MAX(1,view.bounds.size.height);
    [draw setViewport:(MTLViewport){rect.origin.x*sx,rect.origin.y*sy,rect.size.width*sx,rect.size.height*sy,0,1}];
    [draw setFragmentTexture:source atIndex:0];[draw drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[draw endEncoding];
    [drawable addPresentedHandler:^(id<MTLDrawable> shown){if(presented&&shown.presentedTime>0)presented(shown.presentedTime);}];
    [buffer presentDrawable:drawable];[buffer commit];return YES;
}
- (BOOL)waitForGPU:(NSError **)error {
    id<MTLCommandBuffer> fence=[self.queue commandBuffer];[fence commit];[fence waitUntilCompleted];
    if(fence.error){if(error)*error=fence.error;return NO;}
    if(self.lastError.length){if(error)*error=[NSError errorWithDomain:@"RooftopMetal" code:1 userInfo:@{NSLocalizedDescriptionKey:self.lastError}];return NO;}
    return YES;
}
- (CGImageRef)copyFrameWithError:(NSError **)error {
    if(!self.frames)return NULL;
    if(_remote){                                                  // a snapshot of the newest frame the engine finished
        int32_t s=atomic_load(&_remote->latest);if(s<0)return NULL;
        CFDataRef bytes=CFDataCreate(NULL,(UInt8 *)_remoteRing.contents+_remote->slotOffset+s*_remote->slotBytes,_remote->stride*_remote->height);CGDataProviderRef provider=CGDataProviderCreateWithCFData(bytes);CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef image=CGImageCreate(_remote->width,_remote->height,8,32,_remote->stride,color,kCGImageAlphaLast|kCGBitmapByteOrder32Big,provider,NULL,false,kCGRenderingIntentDefault);
        CGColorSpaceRelease(color);CGDataProviderRelease(provider);CFRelease(bytes);return image;
    }
    NSUInteger stride=((self.width*4+255)/256)*256;
    id<MTLBuffer> data=[self.device newBufferWithLength:stride*self.height options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> command=[self.queue commandBuffer];id<MTLBlitCommandEncoder> copy=[command blitCommandEncoder];
    [copy copyFromTexture:_textures[13] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(self.width,self.height,1) toBuffer:data destinationOffset:0 destinationBytesPerRow:stride destinationBytesPerImage:stride*self.height];
    [copy endEncoding];[command commit];[command waitUntilCompleted];
    if(command.error){if(error)*error=command.error;return NULL;}
    CFDataRef bytes=CFDataCreate(NULL,data.contents,stride*self.height);CGDataProviderRef provider=CGDataProviderCreateWithCFData(bytes);CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image=CGImageCreate(self.width,self.height,8,32,stride,color,kCGImageAlphaLast|kCGBitmapByteOrder32Big,provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(color);CGDataProviderRelease(provider);CFRelease(bytes);return image;
}
- (NSDictionary *)diagnostics{if(_remote)return @{@"backend":@"Engine process (JIT)",@"device":self.device.name,@"frames":@(self.frames),@"engineRenderMilliseconds":@(_remote->renderMilliseconds)};return @{@"backend":@"MetalKit",@"device":self.device.name,@"setupMilliseconds":@(self.setupMilliseconds),@"pipelinesFromArchive":@(self.pipelinesFromArchive),@"gpuMilliseconds":@(self.gpuMilliseconds),@"frames":@(self.frames),@"uploadedBytes":@(self.uploadedBytes),@"uploadCalls":@(self.uploadCalls),@"cpuReadbackInDisplayLoop":@NO,@"lastError":self.lastError?:@""};}
@end

@implementation RCMetalCanvas {
    double _firstPresented,_lastPresented,_intervals[600];
    NSUInteger _intervalCount;
}
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device {
    if((self=[super initWithFrame:frame device:device])){
        self.colorPixelFormat=MTLPixelFormatBGRA8Unorm;self.framebufferOnly=YES;
        self.paused=YES;self.enableSetNeedsDisplay=NO;self.autoResizeDrawable=YES;
        self.preferredFramesPerSecond=60;self.delegate=self;
    }return self;
}
- (void)drawInMTKView:(MTKView *)view {
    __weak RCMetalCanvas *weak=self;
    [self.scene presentInView:view rect:self.sceneRect presented:^(double time){
        RCMetalCanvas *canvas=weak;if(!canvas)return;
        @synchronized(canvas){
            if(!canvas->_firstPresented)canvas->_firstPresented=time;
            if(canvas->_lastPresented)canvas->_intervals[canvas->_intervalCount++%600]=(time-canvas->_lastPresented)*1000;
            canvas->_lastPresented=time;canvas.presentedFrames++;
        }
    }];
}
- (NSDictionary *)presentationDiagnostics {
    @synchronized(self){
        NSMutableArray *values=[NSMutableArray array];for(NSUInteger i=0;i<MIN(_intervalCount,600);i++)[values addObject:@(_intervals[i])];
        NSArray *sorted=[values sortedArrayUsingSelector:@selector(compare:)];
        return @{@"measurement":@"CAMetalDrawable presentedTime",@"frames":@(self.presentedFrames),@"firstPresentedTime":@(_firstPresented),@"lastPresentedTime":@(_lastPresented),@"intervalSamples":@(sorted.count),@"medianIntervalMs":sorted.count?sorted[sorted.count/2]:@0,@"p95IntervalMs":sorted.count?sorted[MIN(sorted.count-1,(NSUInteger)(sorted.count*.95))]:@0};
    }
}
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {(void)view;(void)size;}
- (NSView *)hitTest:(NSPoint)point {(void)point;return nil;}
@end
