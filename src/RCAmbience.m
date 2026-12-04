#import "RCAmbience.h"
#import "RCAudioDSP.h"
#import <AVFoundation/AVFoundation.h>
@interface RCAmbience ()
@property (nonatomic,strong) AVAudioEngine *engine;
@property (nonatomic,strong) AVAudioSourceNode *source;
@property (nonatomic,strong) NSMapTable *owners;
@property (nonatomic,copy,readwrite) NSString *lastError;
@end
@implementation RCAmbience { RCAudioState _dsp; }
+ (instancetype)shared {static RCAmbience *instance;static dispatch_once_t once;dispatch_once(&once,^{instance=[RCAmbience new];instance.owners=[NSMapTable weakToStrongObjectsMapTable];});return instance;}
- (void)updateOwner:(id)owner options:(NSDictionary *)options status:(NSDictionary *)status {
 if(![options[@"audio"] boolValue]){[self removeOwner:owner];return;}
 [self.owners setObject:@[options,status] forKey:owner];[self refresh];
}
- (void)removeOwner:(id)owner {[self.owners removeObjectForKey:owner];[self refresh];}
- (void)refresh {
 NSArray *entry=self.owners.objectEnumerator.nextObject;
 if(!entry){[self.engine stop];self.source=nil;self.engine=nil;return;}
 NSDictionary *o=entry[0],*s=entry[1];
 atomic_store(&_dsp.rain,[o[@"rainVolume"] floatValue]*fminf(1,[s[@"rain"] floatValue]+[s[@"wind"] floatValue]*.12));
 atomic_store(&_dsp.city,[o[@"cityVolume"] floatValue]);atomic_store(&_dsp.birds,[o[@"birdsVolume"] floatValue]*[s[@"daylight"] floatValue]*(1-fminf(1,[s[@"rain"] floatValue])));
 atomic_store(&_dsp.train,[s[@"train"] boolValue]?[o[@"cityVolume"] floatValue]:0);
 if(self.engine)return;
 self.engine=[AVAudioEngine new];AVAudioFormat *format=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100 channels:2];RCAudioState *dsp=&_dsp;
 self.source=[[AVAudioSourceNode alloc] initWithFormat:format renderBlock:^OSStatus(BOOL *silent,const AudioTimeStamp *stamp,AVAudioFrameCount count,AudioBufferList *output){
  (void)stamp;*silent=NO;for(AVAudioFrameCount i=0;i<count;i++){float value=RCAudioNext(dsp,44100);for(UInt32 j=0;j<output->mNumberBuffers;j++)((float *)output->mBuffers[j].mData)[i]=value;}return noErr;
 }];[self.engine attachNode:self.source];[self.engine connect:self.source to:self.engine.mainMixerNode format:format];
 NSError *error=nil;if(![self.engine startAndReturnError:&error]){self.lastError=error.localizedDescription;self.engine=nil;self.source=nil;}else self.lastError=nil;
}
@end
