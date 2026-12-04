#import "RooftopCatsRenderer.h"
#import "RooftopCatsOptions.h"
#import "RCSceneCache.h"
#import "RCMetalScene.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <CoreText/CoreText.h>

@interface RooftopCatsRenderer ()
@property(nonatomic,strong) RCMetalScene *metalScene;
@property (nonatomic, strong) JSContext *context;
@property (nonatomic, strong) JSValue *frameFunction;
@property (nonatomic, strong) JSValue *presentationFunction;
@property (nonatomic, strong) JSValue *diagnosticsFunction;
@property (nonatomic, strong) JSValue *timeModeFunction;
@property (nonatomic) RooftopCatsTimeMode appliedTimeMode;
@property (nonatomic, copy) NSDictionary *appliedOptions;
@property (nonatomic) NSTimeInterval timeOrigin;
@property (nonatomic) NSSize viewportSize;
@property (nonatomic) CGFloat viewportScale;
@property (nonatomic, copy) NSDictionary *startupMetrics;
@end

@implementation RooftopCatsRenderer

RooftopCatsTimeMode RooftopCatsValidTimeMode(NSInteger mode) {
    return mode >= RooftopCatsTimeModeCurrent && mode <= RooftopCatsTimeModeCycle
        ? (RooftopCatsTimeMode)mode : RooftopCatsTimeModeCurrent;
}
static void RCFreeTextMask(void *bytes, void *context) { (void)context; free(bytes); }
static NSString *timeModeName(RooftopCatsTimeMode mode) {
    return @[@"current", @"day", @"night", @"sunrise", @"sunset", @"custom", @"cycle"][RooftopCatsValidTimeMode(mode)];
}

static void renderError(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"RooftopCatsRenderer" code:1
                                      userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (instancetype)initWithHTMLURL:(NSURL *)htmlURL shimURL:(NSURL *)shimURL
                  viewportSize:(NSSize)size scale:(CGFloat)scale error:(NSError **)error {
    return [self initWithHTMLURL:htmlURL shimURL:shimURL viewportSize:size scale:scale
                       timeMode:RooftopCatsTimeModeCurrent error:error];
}

- (instancetype)initWithHTMLURL:(NSURL *)htmlURL shimURL:(NSURL *)shimURL
                  viewportSize:(NSSize)size scale:(CGFloat)scale
                      timeMode:(RooftopCatsTimeMode)mode error:(NSError **)error {
    return [self initWithHTMLURL:htmlURL shimURL:shimURL viewportSize:size scale:scale timeMode:mode options:RCDefaultOptions() savedState:nil error:error];
}

- (instancetype)initWithHTMLURL:(NSURL *)htmlURL shimURL:(NSURL *)shimURL viewportSize:(NSSize)size scale:(CGFloat)scale timeMode:(RooftopCatsTimeMode)mode options:(NSDictionary *)options savedState:(NSDictionary *)state error:(NSError **)error {
    self = [super init];
    if (!self) return nil;
    if (!htmlURL || !shimURL) {
        renderError(error, @"The screensaver's scene resources are missing.");
        return nil;
    }
    NSString *html = [NSString stringWithContentsOfURL:htmlURL encoding:NSUTF8StringEncoding error:error];
    if (!html) return nil;
    NSString *shim = [NSString stringWithContentsOfURL:shimURL encoding:NSUTF8StringEncoding error:error];
    if (!shim) return nil;
    NSRange opening = [html rangeOfString:@"<script>"];
    if (opening.location == NSNotFound) {
        renderError(error, @"The scene script is missing.");
        return nil;
    }
    NSUInteger start = NSMaxRange(opening);
    NSRange closing = [html rangeOfString:@"</script>" options:0 range:NSMakeRange(start, html.length - start)];
    if (closing.location == NSNotFound) {
        renderError(error, @"The scene script is incomplete.");
        return nil;
    }
    NSString *source = [html substringWithRange:NSMakeRange(start, closing.location - start)];
    _timeOrigin = NSProcessInfo.processInfo.systemUptime;
    NSTimeInterval origin = _timeOrigin;
    _context = [[JSContext alloc] init];
    NSDictionary *environment=NSProcessInfo.processInfo.environment;
    __block RCMetalScene *preparedMetal=nil;
    dispatch_group_t gpuPreparation=dispatch_group_create();
    if(!environment[@"ROOFTOPCATS_BAKE_DIR"]&&!environment[@"ROOFTOPCATS_DISABLE_METAL"]){
        NSURL *shader=[[htmlURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"RooftopScene.metal"];
        dispatch_group_async(gpuPreparation,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{@autoreleasepool{
            NSError *gpuError=nil;preparedMetal=[[RCMetalScene alloc] initWithShaderURL:shader error:&gpuError];
            if(!preparedMetal&&gpuError)NSLog(@"Rooftop Metal unavailable: %@",gpuError.localizedDescription);
        }});
    }
    _context[@"nativeNow"] = ^double { return (NSProcessInfo.processInfo.systemUptime - origin) * 1000.0; };
    _context[@"nativeDecodeBase64"] = ^NSString *(NSString *encoded) {
        NSData *data = [[NSData alloc] initWithBase64EncodedString:encoded options:0];
        return data ? [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] : @"";
    };
    _context[@"nativeLog"] = ^(JSValue *message) { NSLog(@"Rooftop Cats: %@", message); };
    // One line of heavy typewriter lettering as a coverage mask, for the voice in the void: {w, h, data (Uint8Array, top row
    // first), stops (the x where each character begins, and where the last one ends)}.
    // A few small facts kept between runs (when the singularity was last seen through, which questions it asked): read one,
    // or store it when a number is passed. They live beside the saved world, whatever the "remember the world" setting says.
    _context[@"nativeEventMark"] = ^double(NSString *name, JSValue *value) {
        if (![name isKindOfClass:NSString.class] || !name.length || name.length > 40) return 0;
        NSURL *url = [RCDataDirectory() URLByAppendingPathComponent:@"events.json"];
        NSData *data = [NSData dataWithContentsOfURL:url];
        id stored = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSMutableDictionary *marks = [stored isKindOfClass:NSDictionary.class] ? [stored mutableCopy] : [NSMutableDictionary dictionary];
        if (value.isNumber && isfinite(value.toDouble)) {
            marks[name] = @(value.toDouble);
            [[NSJSONSerialization dataWithJSONObject:marks options:0 error:NULL] writeToURL:url atomically:YES];
        }
        id mark = marks[name];
        return [mark isKindOfClass:NSNumber.class] ? [mark doubleValue] : 0;
    };
    _context[@"nativeTextMask"] = ^id(NSString *text, double pixels) {
        if (![text isKindOfClass:NSString.class] || !text.length || text.length > 80 || !(pixels >= 8 && pixels <= 400)) return NSNull.null;
        JSContext *ctx = JSContext.currentContext;
        CTFontRef font = CTFontCreateWithName(CFSTR("AmericanTypewriter-Bold"), pixels, NULL);   // a stand-in is substituted where the Mac lacks it
        NSAttributedString *string = [[NSAttributedString alloc] initWithString:text attributes:@{(id)kCTFontAttributeName: (__bridge id)font, (id)kCTForegroundColorFromContextAttributeName: @YES, (id)kCTStrokeWidthAttributeName: @(-3.5)}];   // filled and stroked: heavier still
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)string);
        CGFloat ascent = 0, descent = 0, leading = 0; double width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
        size_t pad = (size_t)ceil(pixels * 0.14), w = (size_t)ceil(width) + pad * 2, h = (size_t)ceil(ascent + descent) + pad * 2;
        uint8_t *bytes = calloc(w * h, 1);
        CGContextRef cg = bytes ? CGBitmapContextCreate(bytes, w, h, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly) : NULL;
        if (!cg) { free(bytes); CFRelease(line); CFRelease(font); return NSNull.null; }
        CGContextSetTextPosition(cg, pad, pad + descent); CTLineDraw(line, cg); CGContextRelease(cg);
        NSMutableArray *stops = [NSMutableArray array];
        for (NSUInteger k = 0; k <= text.length; k++) [stops addObject:@(pad + CTLineGetOffsetForStringIndex(line, (CFIndex)k, NULL))];
        CFRelease(line); CFRelease(font);
        JSObjectRef array = JSObjectMakeTypedArrayWithBytesNoCopy(ctx.JSGlobalContextRef, kJSTypedArrayTypeUint8Array, bytes, w * h, RCFreeTextMask, NULL, NULL);
        if (!array) { free(bytes); return NSNull.null; }
        return @{@"w": @(w), @"h": @(h), @"stops": stops, @"data": [JSValue valueWithJSValueRef:array inContext:ctx]};
    };
    [_context evaluateScript:shim withSourceURL:shimURL];
    if (_context.exception) {
        renderError(error, _context.exception.toString);
        return nil;
    }
    [self setViewportSize:size scale:scale];
    _appliedTimeMode = RooftopCatsValidTimeMode(mode);
    _context[@"window"][@"rooftopCatsTimeMode"] = timeModeName(_appliedTimeMode);
    _appliedOptions = RCNormalizeOptions(options);
    _context[@"window"][@"rooftopCatsOptions"] = _appliedOptions;
    if (state) _context[@"window"][@"rooftopCatsSavedState"] = state;
    _context[@"window"][@"rooftopCatsRenderScale"] = @(RCRenderScaleFor(size, scale, _appliedOptions));
    NSTimeInterval cacheStart=NSProcessInfo.processInfo.systemUptime;
    RCInstallSceneCache(_context,htmlURL,html);
    NSTimeInterval cacheEnd=NSProcessInfo.processInfo.systemUptime;
    dispatch_group_wait(gpuPreparation,DISPATCH_TIME_FOREVER);
    _metalScene=preparedMetal;if(_metalScene)[_metalScene installInContext:_context];
    NSTimeInterval scriptStart=NSProcessInfo.processInfo.systemUptime;
    [_context evaluateScript:source withSourceURL:htmlURL];
    if (_context.exception) {
        renderError(error, _context.exception.toString);
        return nil;
    }
    _startupMetrics=@{@"cacheLoadMs":@((cacheEnd-cacheStart)*1000),@"GPUWaitAfterCacheMs":@((scriptStart-cacheEnd)*1000),@"scriptMs":@((NSProcessInfo.processInfo.systemUptime-scriptStart)*1000),@"baked":@([[_context evaluateScript:@"typeof tvBaked !== 'undefined' && tvBaked"] toBool])};
    _frameFunction = _context[@"window"][@"rooftopCatsFrame"];
    _presentationFunction = _context[@"__nativePresentation"];
    _diagnosticsFunction = _context[@"__nativeDiagnostics"];
    _timeModeFunction = _context[@"window"][@"rooftopCatsSetTimeMode"];
    if (_frameFunction.isUndefined || (!_metalScene && _context[@"__nativePixels"].isNull) || (_metalScene&&!_metalScene.frames)) {
        renderError(error, @"The scene did not produce its first frame.");
        return nil;
    }
    return self;
}

- (BOOL)setTimeMode:(RooftopCatsTimeMode)mode error:(NSError **)error {
    mode = RooftopCatsValidTimeMode(mode);
    if (mode == self.appliedTimeMode) return YES;
    self.context.exception = nil;
    [self.timeModeFunction callWithArguments:@[timeModeName(mode)]];
    if (self.context.exception) {
        renderError(error, self.context.exception.toString);
        return NO;
    }
    self.appliedTimeMode = mode;
    return YES;
}

- (BOOL)configureWithOptions:(NSDictionary *)options error:(NSError **)error {
    NSDictionary *next=RCNormalizeOptions(options);
    if([next isEqual:self.appliedOptions]) return YES;
    self.context.exception=nil;
    JSValue *result=[self.context[@"window"][@"rooftopCatsConfigure"] callWithArguments:@[next]];
    if(self.context.exception || [result[@"reload"] toBool]) { renderError(error,self.context.exception.toString ?: @"Scene configuration requires a reload.");return NO;}
    self.appliedOptions=next;return YES;
}
- (NSDictionary *)stateSnapshot { return [self.context[@"window"][@"rooftopCatsExportState"] callWithArguments:@[]].toDictionary; }
- (NSDictionary *)status { return [self.context[@"window"][@"rooftopCatsStatus"] callWithArguments:@[]].toDictionary; }

- (NSTimeInterval)elapsedMilliseconds {
    return (NSProcessInfo.processInfo.systemUptime - self.timeOrigin) * 1000.0;
}

- (void)setViewportSize:(NSSize)size scale:(CGFloat)scale {
    size = NSMakeSize(MAX(1, size.width), MAX(1, size.height));
    scale = MAX(1, scale);
    if (NSEqualSizes(size, self.viewportSize) && scale == self.viewportScale) return;
    self.viewportSize = size;
    self.viewportScale = scale;
    [self.context[@"__nativeSetViewport"] callWithArguments:@[@(size.width), @(size.height), @(scale)]];
}

- (BOOL)renderAtTime:(NSTimeInterval)milliseconds error:(NSError **)error {
    self.context.exception = nil;
    JSValue *result = [self.frameFunction callWithArguments:@[@(milliseconds)]];
    if (self.context.exception || !result.toBool) {
        renderError(error, self.context.exception.toString ?: @"The scene could not render a frame.");
        return NO;
    }
    // JavaScriptCore manages collection; forcing a full collection every 900
    // frames introduces a recurring animation hitch even with GPU rendering.
    return YES;
}

- (NSRect)presentationRect {
    NSArray *values = [self.presentationFunction callWithArguments:@[]].toArray;
    if (values.count != 4) return NSZeroRect;
    return NSMakeRect([values[0] doubleValue], [values[1] doubleValue],
                      [values[2] doubleValue], [values[3] doubleValue]);
}

- (NSDictionary *)diagnostics {
    NSMutableDictionary *result=[[self.diagnosticsFunction callWithArguments:@[]].toDictionary mutableCopy];
    result[@"startup"]=self.startupMetrics?:@{};if(self.metalScene)result[@"metal"]=self.metalScene.diagnostics;return result;
}

- (CGImageRef)copyFrameWithError:(NSError **)error {
    if(self.metalScene)return [self.metalScene copyFrameWithError:error];
    JSContext *context = self.context;
    size_t width = [context[@"__nativeCanvas"][@"width"] toUInt32];
    size_t height = [context[@"__nativeCanvas"][@"height"] toUInt32];
    JSValueRef exception = NULL;
    JSObjectRef pixels = JSValueToObject(context.JSGlobalContextRef, context[@"__nativePixels"].JSValueRef, &exception);
    if (!pixels || exception || !width || !height || width > 4096 || height > 4096) {
        renderError(error, @"Invalid scene pixel surface.");
        return NULL;
    }
    size_t length = JSObjectGetTypedArrayByteLength(context.JSGlobalContextRef, pixels, &exception);
    if (exception || length != width * height * 4) {
        renderError(error, @"The scene pixel buffer has an unexpected size.");
        return NULL;
    }
    const UInt8 *bytes = JSObjectGetTypedArrayBytesPtr(context.JSGlobalContextRef, pixels, &exception);
    if (exception || !bytes) {
        renderError(error, @"The scene pixel buffer is unavailable.");
        return NULL;
    }
    // Copy before the next JS call: JavaScriptCore owns and may move this buffer.
    CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)length);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, colorSpace,
        kCGImageAlphaLast | kCGBitmapByteOrder32Big, provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(colorSpace);
    CGDataProviderRelease(provider);
    CFRelease(data);
    if (!image) renderError(error, @"Could not create the native scene image.");
    return image;
}

@end
