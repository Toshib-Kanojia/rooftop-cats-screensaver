#import <Foundation/Foundation.h>
@interface RCAmbience : NSObject
@property (nonatomic, copy, readonly) NSString *lastError;
+ (instancetype)shared;
- (void)updateOwner:(id)owner options:(NSDictionary *)options status:(NSDictionary *)status;
- (void)removeOwner:(id)owner;
@end
