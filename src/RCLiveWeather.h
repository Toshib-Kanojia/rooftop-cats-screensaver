#import <Foundation/Foundation.h>
// Real-time weather for a city, from Open-Meteo (free, no account). Only the city name is sent; the
// conditions are refreshed every 15 minutes and mapped onto the scene's weather names.
@interface RCLiveWeather : NSObject
+ (instancetype)shared;
- (void)setCity:(NSString *)city;            // empty stops it
@property (atomic, readonly, copy) NSString *weather;   // a scene weather name, or nil until the first reading arrives
@property (atomic, readonly, copy) NSString *status;    // one line for the Options window: the place, conditions and when, or what went wrong
@end
