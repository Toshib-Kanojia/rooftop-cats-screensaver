#import "RooftopCatsView.h"
#import "RooftopCatsOptions.h"
@interface RCPreviewDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic,strong) NSWindow *window,*profiles;
@property (nonatomic,strong) RooftopCatsView *saver;
@property (nonatomic,strong) NSTextView *profileText;
@property (nonatomic,strong) NSTimer *timer;
@property (nonatomic) NSTimeInterval lastFrame,lastProfile;
@property (nonatomic) BOOL smoke;
@end
@implementation RCPreviewDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
 self.smoke=[NSProcessInfo.processInfo.arguments containsObject:@"--smoke"];
 NSMenu *menu=[NSMenu new],*app=[NSMenu new],*scene=[NSMenu new];NSMenuItem *appRoot=[NSMenuItem new],*sceneRoot=[NSMenuItem new];appRoot.submenu=app;sceneRoot.submenu=scene;sceneRoot.title=@"Scene";[menu addItem:appRoot];[menu addItem:sceneRoot];
 [app addItemWithTitle:@"About Rooftop Cats" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];[app addItem:NSMenuItem.separatorItem];[app addItemWithTitle:@"Quit Rooftop Cats" action:@selector(terminate:) keyEquivalent:@"q"];
 NSArray *names=@[@"Settings…",@"Pause / Resume",@"Neighborhood…",@"Export Diagnostics…",@"Save Picture…",@"Full Screen"];
 NSArray *actions=@[NSStringFromSelector(@selector(settings:)),NSStringFromSelector(@selector(pause:)),NSStringFromSelector(@selector(neighborhood:)),NSStringFromSelector(@selector(exportDiagnostics:)),NSStringFromSelector(@selector(savePicture:)),NSStringFromSelector(@selector(fullscreen:))];
 for(NSUInteger i=0;i<names.count;i++){NSMenuItem *item=[scene addItemWithTitle:names[i] action:NSSelectorFromString(actions[i]) keyEquivalent:@[@",",@" ",@"i",@"d",@"s",@"f"][i]];item.target=self;}NSApp.mainMenu=menu;
 self.window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1120,674) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];self.window.title=@"Rooftop Cats";self.window.minSize=NSMakeSize(700,450);self.window.delegate=self;self.window.releasedWhenClosed=NO;[self.window center];
 NSView *root=self.window.contentView;self.saver=[[RooftopCatsView alloc] initWithFrame:NSMakeRect(0,44,1120,630) isPreview:YES];self.saver.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;[root addSubview:self.saver];
 for(NSUInteger i=0;i<4;i++){NSButton *button=[NSButton buttonWithTitle:@[@"Settings",@"Pause / Resume",@"Neighborhood",@"Save Picture"][i] target:self action:NSSelectorFromString(actions[i==3?4:i])];button.frame=NSMakeRect(16+i*150,7,142,30);[root addSubview:button];}
 [self.saver startAnimation];if(!self.smoke){[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];}
 __weak RCPreviewDelegate *weakSelf=self;self.timer=[NSTimer scheduledTimerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer){(void)timer;RCPreviewDelegate *v=weakSelf;NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;if(now-v.lastFrame>=v.saver.animationTimeInterval-.001){[v.saver animateOneFrame];v.lastFrame=now;}if(v.profiles.visible&&now-v.lastProfile>1){[v refreshProfiles];v.lastProfile=now;}}];
 if(self.smoke)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(),^{NSDictionary *report=[self.saver diagnosticReport];puts([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:NULL] encoding:NSUTF8StringEncoding].UTF8String);BOOL ok=self.saver.sceneReady&&self.saver.displayedFrames>30&&!self.saver.lastRenderError;[self.saver stopAnimation];exit(ok?0:1);});
}
- (void)settings:(id)sender {if(!self.saver.settingsPanel.visible)[self.window beginSheet:self.saver.configureSheet completionHandler:nil];}
- (void)pause:(id)sender {if(self.saver.isAnimating)[self.saver stopAnimation];else[self.saver startAnimation];}
- (void)fullscreen:(id)sender {[self.window toggleFullScreen:nil];}
- (void)neighborhood:(id)sender {
 if(!self.profiles){self.profiles=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,540,540) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];self.profiles.title=@"Neighborhood";self.profiles.releasedWhenClosed=NO;NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:self.profiles.contentView.bounds];scroll.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;scroll.hasVerticalScroller=YES;self.profileText=[[NSTextView alloc] initWithFrame:scroll.bounds];self.profileText.editable=NO;self.profileText.textContainerInset=NSMakeSize(20,20);self.profileText.autoresizingMask=NSViewWidthSizable;self.profileText.font=[NSFont systemFontOfSize:14];scroll.documentView=self.profileText;[self.profiles.contentView addSubview:scroll];[self.profiles center];}
 [self refreshProfiles];[self.profiles makeKeyAndOrderFront:nil];
}
- (void)refreshProfiles {
 NSDictionary *s=self.saver.sceneStatus?:@{};NSMutableString *text=[NSMutableString stringWithFormat:@"%@ · %@\n%@ · %@\n\n%.1f fps · %.1f ms per frame\nGarden age: %.2f days · Returning visits: %@\n\n",s[@"world"]?:@"Loading",s[@"experience"]?:@"",s[@"weather"]?:@"",s[@"season"]?:@"",self.saver.measuredFPS,self.saver.renderMilliseconds,[s[@"gardenDays"] doubleValue],s[@"visits"]?:@0];
 for(NSDictionary *c in s[@"cats"])[text appendFormat:@"%@ · %@ · Energy %.0f%%\n%@\n%@ in %@ · Friend: %@\n%@\n\n",c[@"name"],c[@"coat"],[c[@"energy"] doubleValue]*100,c[@"temperament"]?:@"",c[@"state"],c[@"region"],c[@"friend"]?:@"Getting acquainted",c[@"routine"]?:@""];
 [text appendString:@"Recent happenings\n"];for(NSDictionary *e in s[@"events"])[text appendFormat:@"• %@\n",e[@"text"]];self.profileText.string=text;
}
- (void)exportDiagnostics:(id)sender {NSSavePanel *panel=[NSSavePanel savePanel];panel.nameFieldStringValue=@"Rooftop-Cats-Diagnostics.json";[panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){if(response==NSModalResponseOK){NSData *data=[NSJSONSerialization dataWithJSONObject:[self.saver diagnosticReport] options:NSJSONWritingPrettyPrinted error:NULL];[data writeToURL:panel.URL atomically:YES];}}];}
- (void)savePicture:(id)sender {if(!self.saver.frameImage)return;NSSavePanel *panel=[NSSavePanel savePanel];panel.nameFieldStringValue=@"Rooftop-Cats.png";[panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){if(response==NSModalResponseOK){NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:self.saver.frameImage.TIFFRepresentation];[[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:panel.URL atomically:YES];}}];}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {return YES;}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
 [self.timer invalidate];[self.saver stopAnimation];__block BOOL replied=NO;void (^finish)(void)=^{if(!replied){replied=YES;[sender replyToApplicationShouldTerminate:YES];}};dispatch_async(self.saver.renderQueue, ^{dispatch_async(dispatch_get_main_queue(),finish);});dispatch_after(dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC),dispatch_get_main_queue(),finish);return NSTerminateLater;
}
- (void)applicationWillTerminate:(NSNotification *)notification {[self.timer invalidate];[self.saver stopAnimation];}
@end
int main(void){@autoreleasepool{[NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];RCPreviewDelegate *delegate=[RCPreviewDelegate new];NSApp.delegate=delegate;[NSApp run];}return 0;}
