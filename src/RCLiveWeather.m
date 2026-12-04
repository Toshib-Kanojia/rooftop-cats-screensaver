#import "RCLiveWeather.h"
#import <os/log.h>

static NSString *RCSceneWeather(NSInteger code, double cloud) {
    if (code <= 1) return @"clear";
    if (code == 2) return cloud > 60 ? @"cloudy" : @"clear";
    if (code == 3 || code == 45 || code == 48) return @"cloudy";
    if ((code >= 51 && code <= 57) || code == 61 || code == 80) return @"drizzle";
    if ((code >= 63 && code <= 67) || code == 81 || code == 82) return @"rain";
    if (code == 71 || code == 77 || code == 85) return @"flurries";
    if (code == 73 || code == 75 || code == 86) return @"snow";
    if (code >= 95) return @"storm";
    return @"cloudy";
}

@interface RCLiveWeather ()
@property (atomic, copy) NSString *weather;
@property (atomic, copy) NSString *status;
@property (nonatomic, copy) NSString *currentCity;
@property (nonatomic) double latitude, longitude;
@property (nonatomic, copy) NSString *place;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) NSUInteger generation;
@end

@implementation RCLiveWeather
+ (instancetype)shared { static RCLiveWeather *instance; static dispatch_once_t once; dispatch_once(&once, ^{ instance = [RCLiveWeather new]; }); return instance; }

- (void)setCity:(NSString *)city {
    city = [city stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([city isEqualToString:self.currentCity ?: @""]) return;
        self.currentCity = city; self.place = nil; self.weather = nil; self.generation++; self.status = city.length ? [NSString stringWithFormat:@"Looking up %@…", city] : @"";
        [self.timer invalidate]; self.timer = nil;
        if (!city.length) return;
        [self refresh];
        __weak RCLiveWeather *weak = self;
        self.timer = [NSTimer scheduledTimerWithTimeInterval:15 * 60 repeats:YES block:^(NSTimer *t) { (void)t; [weak refresh]; }];
    });
}

- (void)fetch:(NSURL *)url then:(void (^)(NSDictionary *json))done {
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if (![json isKindOfClass:NSDictionary.class]) { os_log(OS_LOG_DEFAULT, "RooftopCats: real-time weather unavailable (%{public}@), keeping automatic weather", error.localizedDescription ?: @"no data"); json = nil; self.status = @"Can’t reach the weather service right now. Using automatic weather."; }
        dispatch_async(dispatch_get_main_queue(), ^{ done(json); });
    }] resume];
}

- (void)refresh {
    NSUInteger generation = self.generation; NSString *city = self.currentCity;
    if (!city.length) return;
    void (^current)(void) = ^{
        NSString *q = [NSString stringWithFormat:@"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current=weather_code,cloud_cover,wind_speed_10m", self.latitude, self.longitude];
        [self fetch:[NSURL URLWithString:q] then:^(NSDictionary *json) {
            NSDictionary *now = json[@"current"];
            if (generation != self.generation || ![now isKindOfClass:NSDictionary.class]) return;
            self.weather = RCSceneWeather([now[@"weather_code"] integerValue], [now[@"cloud_cover"] doubleValue]);
            NSDateFormatter *f = [NSDateFormatter new]; f.timeStyle = NSDateFormatterShortStyle; f.dateStyle = NSDateFormatterNoStyle;
            self.status = [NSString stringWithFormat:@"%@ · %@ · updated %@", self.place, self.weather, [f stringFromDate:NSDate.date]];
            os_log(OS_LOG_DEFAULT, "RooftopCats: weather for %{public}@: code %ld, cloud %.0f%% -> %{public}@", self.place, (long)[now[@"weather_code"] integerValue], [now[@"cloud_cover"] doubleValue], self.weather);
        }];
    };
    if (self.place) { current(); return; }
    NSURLComponents *geo = [NSURLComponents componentsWithString:@"https://geocoding-api.open-meteo.com/v1/search"];
    geo.queryItems = @[[NSURLQueryItem queryItemWithName:@"count" value:@"1"], [NSURLQueryItem queryItemWithName:@"name" value:city]];
    [self fetch:geo.URL then:^(NSDictionary *json) {
        NSDictionary *hit = [json[@"results"] isKindOfClass:NSArray.class] ? [json[@"results"] firstObject] : nil;
        if (generation != self.generation) return;
        if (![hit isKindOfClass:NSDictionary.class]) { os_log(OS_LOG_DEFAULT, "RooftopCats: real-time weather: city not found: %{public}@", city); if (json) self.status = [NSString stringWithFormat:@"Couldn’t find “%@”. Try the city’s English name.", city]; return; }
        self.latitude = [hit[@"latitude"] doubleValue]; self.longitude = [hit[@"longitude"] doubleValue];
        self.place = [hit[@"country"] length] ? [NSString stringWithFormat:@"%@, %@", hit[@"name"], hit[@"country"]] : hit[@"name"];
        current();
    }];
}
@end
