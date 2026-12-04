#import <Foundation/Foundation.h>
#import "RooftopCatsRenderer.h"
#import "RooftopCatsOptions.h"
int main(int argc,const char **argv){@autoreleasepool{
    if(argc!=3)return 2;
    NSError *error=nil;NSMutableDictionary *options=[RCDefaultOptions() mutableCopy];
    options[@"art"]=@"detailed";options[@"quality"]=@"smooth";options[@"weather"]=@"clear";
    RooftopCatsRenderer *renderer=[[RooftopCatsRenderer alloc] initWithHTMLURL:[NSURL fileURLWithPath:@(argv[1])] shimURL:[NSURL fileURLWithPath:@(argv[2])] viewportSize:NSMakeSize(3840,2160) scale:1 timeMode:RooftopCatsTimeModeSunset options:options savedState:nil error:&error];
    if(!renderer){fprintf(stderr,"%s\n",error.localizedDescription.UTF8String);return 1;}
    puts("Baked lossless world surfaces and all cloud geometry.");
}return 0;}
