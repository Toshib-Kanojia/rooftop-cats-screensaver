#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
// Starts decoding the startup cache in the background (once per process, again after it was released).
void RCPrepareSceneCache(NSURL *htmlURL);
void RCInstallSceneCache(JSContext *context, NSURL *htmlURL, NSString *html);
