#import "RooftopCatsView.h"
#import "RooftopCatsOptions.h"
#import "RCLiveWeather.h"
#import <ScreenSaver/ScreenSaver.h>

// The Options window: one short page of the choices people actually change. Everything else keeps its saved
// value (or the default), so nothing is lost by not showing it.
//
// macOS may release the screensaver view while its Options window is still open, which would leave every button
// pointing at nothing. A single controller owns the window for the life of the process, so it always responds.

static NSString *const RCSettingsChanged = @"com.toshib.rooftopcats.settingsChanged";

@interface RCSettingsBackground : NSView
@end
@implementation RCSettingsBackground
- (void)drawRect:(NSRect)rect { (void)rect; [NSColor.windowBackgroundColor setFill]; NSRectFill(self.bounds); }
@end

@interface RCSettingsController : NSObject
@property (nonatomic, strong) NSPanel *panel;
@property (nonatomic, strong) NSUserDefaults *prefs;
@property (nonatomic, strong) NSPopUpButton *time, *weather, *world, *mood;
@property (nonatomic, strong) NSSegmentedControl *energy, *festival, *skyEvents, *trainRepairs, *detail;
@property (nonatomic, strong) NSButton *sound;
@property (nonatomic, strong) NSTextField *city, *cityLabel, *status;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *rows;
@property (nonatomic, strong) NSArray<NSView *> *header, *footer;
+ (instancetype)shared;
@end

@implementation RCSettingsController
+ (instancetype)shared { static RCSettingsController *c; static dispatch_once_t once; dispatch_once(&once, ^{ c = [RCSettingsController new]; }); return c; }

static const CGFloat W = 470, LABEL_X = 24, LABEL_W = 116, CONTROL_X = 150, CONTROL_W = 296;
static NSTextField *rcLabel(NSView *v, NSString *text, CGFloat y) {
    NSTextField *f = [NSTextField labelWithString:text]; f.alignment = NSTextAlignmentRight; f.frame = NSMakeRect(LABEL_X, y + 3, LABEL_W, 20); [v addSubview:f]; return f;
}
static NSPopUpButton *rcPopup(NSView *v, NSArray<NSString *> *names, NSArray *values, CGFloat y, NSString *label) {
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(CONTROL_X - 3, y, CONTROL_W + 6, 26) pullsDown:NO];
    [p addItemsWithTitles:names]; for (NSUInteger i = 0; i < values.count; i++) [p itemAtIndex:i].representedObject = values[i];
    p.accessibilityLabel = label; [v addSubview:p]; return p;
}
static NSSegmentedControl *rcSegments(NSView *v, NSArray<NSString *> *names, CGFloat y, NSString *label) {
    NSSegmentedControl *s = [NSSegmentedControl segmentedControlWithLabels:names trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:nil];
    s.frame = NSMakeRect(CONTROL_X, y, CONTROL_W, 26); s.segmentDistribution = NSSegmentDistributionFillEqually; s.accessibilityLabel = label; [v addSubview:s]; return s;
}

- (void)row:(NSArray<NSView *> *)views height:(CGFloat)h { [self.rows addObject:@{@"views": views, @"h": @(h)}]; }

- (void)build {
    self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, W, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    self.panel.title = @"Rooftop Cats"; self.panel.releasedWhenClosed = NO; self.panel.hidesOnDeactivate = NO; self.panel.worksWhenModal = YES;
    NSView *v = [[RCSettingsBackground alloc] initWithFrame:NSMakeRect(0, 0, W, 400)]; v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; self.panel.contentView = v;
    self.rows = [NSMutableArray array];

    NSTextField *title = [NSTextField labelWithString:@"Rooftop Cats"]; title.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold]; [v addSubview:title];
    NSTextField *sub = [NSTextField labelWithString:@"A cozy neighborhood of rooftop cats."]; sub.textColor = NSColor.secondaryLabelColor; [v addSubview:sub];
    self.header = @[title, sub];

    self.time = rcPopup(v, @[@"Follow my clock", @"Always day", @"Always night", @"Sunrise", @"Sunset", @"Day and night cycle"], @[@0, @1, @2, @3, @4, @6], 0, @"Time");
    [self row:@[rcLabel(v, @"Time", 0), self.time] height:38];
    self.weather = rcPopup(v, @[@"Automatic", @"Real-time for my city", @"Clear", @"Cloudy", @"Rain", @"Storm", @"Snow"], @[@"auto", @"live", @"clear", @"cloudy", @"rain", @"storm", @"snow"], 0, @"Weather");
    self.weather.target = self; self.weather.action = @selector(weatherChanged:);
    [self row:@[rcLabel(v, @"Weather", 0), self.weather] height:38];
    self.cityLabel = rcLabel(v, @"City", 0);
    self.city = [[NSTextField alloc] initWithFrame:NSZeroRect]; self.city.placeholderString = @"Mumbai, London, Tokyo…"; self.city.accessibilityLabel = @"City for real-time weather"; [v addSubview:self.city];
    self.status = [NSTextField labelWithString:@""]; self.status.font = [NSFont systemFontOfSize:11]; self.status.textColor = NSColor.secondaryLabelColor; self.status.lineBreakMode = NSLineBreakByTruncatingTail; [v addSubview:self.status];
    [self row:@[self.cityLabel, self.city, self.status] height:52];
    self.world = rcPopup(v, @[@"Original rooftops", @"Greenhouse garden", @"Harbor", @"Bookshop terrace"], @[@"rooftops", @"greenhouse", @"harbor", @"bookshop"], 0, @"Rooftop");
    [self row:@[rcLabel(v, @"Rooftop", 0), self.world] height:38];
    self.mood = rcPopup(v, @[@"Everyday", @"Monsoon evening", @"Last train home", @"Early morning", @"Winter gathering", @"Lantern night"], @[@"everyday", @"monsoon", @"last-train", @"morning", @"winter", @"lanterns"], 0, @"Mood");
    [self row:@[rcLabel(v, @"Mood", 0), self.mood] height:42];
    self.energy = rcSegments(v, @[@"Sleepy", @"Everyday", @"Playful"], 0, @"How active the cats are");
    [self row:@[rcLabel(v, @"Cats", 0), self.energy] height:38];
    self.festival = rcSegments(v, @[@"Automatic", @"On", @"Off"], 0, @"Festival lights");
    [self row:@[rcLabel(v, @"Festival lights", 0), self.festival] height:38];
    self.skyEvents = rcSegments(v, @[@"Off", @"Sometimes", @"Often"], 0, @"Supernovas and meteor showers");
    [self row:@[rcLabel(v, @"Night sky events", 0), self.skyEvents] height:38];
    self.trainRepairs = rcSegments(v, @[@"Off", @"Sometimes", @"Often"], 0, @"Train breakdowns the cats fix");
    [self row:@[rcLabel(v, @"Train repairs", 0), self.trainRepairs] height:42];
    self.detail = rcSegments(v, @[@"Automatic", @"Standard", @"High", @"Ultra"], 0, @"How finely the scene is drawn: automatic matches this display");
    [self row:@[rcLabel(v, @"Detail", 0), self.detail] height:42];
    self.sound = [NSButton checkboxWithTitle:@"Ambient sound" target:nil action:nil]; [v addSubview:self.sound];
    [self row:@[self.sound] height:30];

    NSButton *reset = [NSButton buttonWithTitle:@"Reset" target:self action:@selector(reset:)]; [v addSubview:reset];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)]; cancel.keyEquivalent = @"\e"; [v addSubview:cancel];
    NSButton *save = [NSButton buttonWithTitle:@"Save" target:self action:@selector(save:)]; save.keyEquivalent = @"\r"; [v addSubview:save];
    self.footer = @[reset, cancel, save];
}

// rows are laid out top-down; a hidden row takes no space and the window shrinks to fit
- (void)layout {
    CGFloat body = 0;
    for (NSDictionary *r in self.rows) if (![r[@"views"][0] isHidden]) body += [r[@"h"] doubleValue];
    const CGFloat top = 84, bottom = 62, H = top + body + bottom;
    NSRect f = self.panel.frame; CGFloat dh = H - self.panel.contentView.frame.size.height;
    [self.panel setFrame:NSMakeRect(f.origin.x, f.origin.y - dh, f.size.width, f.size.height + dh) display:YES];
    ((NSView *)self.header[0]).frame = NSMakeRect(24, H - 46, 300, 24); ((NSView *)self.header[1]).frame = NSMakeRect(24, H - 68, 400, 18);
    CGFloat y = H - top;
    for (NSDictionary *r in self.rows) {
        NSArray<NSView *> *vs = r[@"views"]; if (vs[0].isHidden) continue;
        CGFloat h = [r[@"h"] doubleValue], cy = y - 28;
        if (vs.count == 1) vs[0].frame = NSMakeRect(CONTROL_X, cy + 2, CONTROL_W, 22);                         // a checkbox
        else {
            vs[0].frame = NSMakeRect(LABEL_X, cy + 3, LABEL_W, 20);
            vs[1].frame = [vs[1] isKindOfClass:NSPopUpButton.class] ? NSMakeRect(CONTROL_X - 3, cy, CONTROL_W + 6, 26) : NSMakeRect(CONTROL_X, cy + 1, CONTROL_W, 24);
            if (vs.count > 2) vs[2].frame = NSMakeRect(CONTROL_X, cy - 19, CONTROL_W, 16);                        // the status under the city field
        }
        y -= h;
    }
    ((NSView *)self.footer[0]).frame = NSMakeRect(20, 16, 90, 30); ((NSView *)self.footer[1]).frame = NSMakeRect(W - 206, 16, 90, 30); ((NSView *)self.footer[2]).frame = NSMakeRect(W - 110, 16, 90, 30);
}

static void rcSelect(NSPopUpButton *p, id value) { for (NSMenuItem *item in p.itemArray) if ([item.representedObject isEqual:value]) { [p selectItem:item]; return; } [p selectItemAtIndex:0]; }
static NSInteger rcIndex(NSArray *list, id value, NSInteger fallback) { NSUInteger i = [list indexOfObject:value]; return i == NSNotFound ? fallback : (NSInteger)i; }

- (void)show:(NSDictionary *)options time:(NSInteger)time {
    NSDictionary *o = RCNormalizeOptions(options);
    NSInteger t = RooftopCatsValidTimeMode(time); rcSelect(self.time, @(t == 5 ? 0 : t));
    NSString *w = o[@"weather"]; rcSelect(self.weather, [w isEqual:@"drizzle"] ? @"rain" : [w isEqual:@"flurries"] ? @"snow" : w);
    self.city.stringValue = o[@"liveCity"] ?: @"";
    rcSelect(self.world, o[@"world"]); rcSelect(self.mood, o[@"experience"]);
    self.energy.selectedSegment = rcIndex(@[@"sleepy", @"everyday", @"lively"], o[@"activity"], 1);
    self.festival.selectedSegment = rcIndex(@[@"auto", @"on", @"off"], o[@"festival"], 0);
    self.detail.selectedSegment = rcIndex(@[@"auto", @"standard", @"high", @"ultra"], o[@"detail"], 0);
    self.skyEvents.selectedSegment = rcIndex(@[@"off", @"sometimes", @"often"], o[@"skyEvents"], 1);
    self.trainRepairs.selectedSegment = rcIndex(@[@"off", @"sometimes", @"often"], o[@"trainRepairs"], 1);
    self.sound.state = [o[@"audio"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    [self weatherChanged:nil];
}

- (void)weatherChanged:(id)sender {
    BOOL live = [self.weather.selectedItem.representedObject isEqual:@"live"];
    self.city.hidden = !live; self.cityLabel.hidden = !live; self.status.hidden = !live;
    [self refreshStatus]; [self layout];
}
- (void)refreshStatus {
    NSString *s = RCLiveWeather.shared.status;
    self.status.stringValue = s.length ? s : @"Type a city, then Save.";
}

- (NSDictionary *)draft {
    // start from what is saved, so settings not shown here keep their values
    NSMutableDictionary *o = [RCNormalizeOptions([self.prefs dictionaryForKey:@"OptionsV4"]) mutableCopy];
    o[@"weather"] = self.weather.selectedItem.representedObject ?: @"auto";
    o[@"liveCity"] = [self.city.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    o[@"world"] = self.world.selectedItem.representedObject ?: @"rooftops";
    o[@"experience"] = self.mood.selectedItem.representedObject ?: @"everyday";
    o[@"activity"] = @[@"sleepy", @"everyday", @"lively"][MAX(0, MIN(2, self.energy.selectedSegment))];
    o[@"festival"] = @[@"auto", @"on", @"off"][MAX(0, MIN(2, self.festival.selectedSegment))];
    o[@"detail"] = @[@"auto", @"standard", @"high", @"ultra"][MAX(0, MIN(3, self.detail.selectedSegment))];
    o[@"skyEvents"] = @[@"off", @"sometimes", @"often"][MAX(0, MIN(2, self.skyEvents.selectedSegment))];
    o[@"trainRepairs"] = @[@"off", @"sometimes", @"often"][MAX(0, MIN(2, self.trainRepairs.selectedSegment))];
    o[@"audio"] = @(self.sound.state == NSControlStateValueOn);
    o[@"quality"] = @"smooth";                            // always the full frame rate
    return RCNormalizeOptions(o);
}

- (NSPanel *)panelForPreferences:(NSUserDefaults *)prefs {
    if (!self.panel) [self build];
    self.prefs = prefs; [prefs synchronize];
    [self show:[prefs dictionaryForKey:@"OptionsV4"] time:[prefs integerForKey:@"TimeMode"]];
    [self.timer invalidate];
    __weak RCSettingsController *weak = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { RCSettingsController *me = weak; if (!me || !me.panel.visible) { [t invalidate]; return; } if (!me.status.hidden) [me refreshStatus]; }];
    return self.panel;
}

- (void)close:(NSModalResponse)response {
    [self.timer invalidate]; self.timer = nil;
    NSPanel *p = self.panel;
    if (p.sheetParent) [p.sheetParent endSheet:p returnCode:response];
    else if (NSApp.modalWindow == p) [NSApp stopModalWithCode:response];
    else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [NSApp endSheet:p returnCode:response];
#pragma clang diagnostic pop
    }
    [p orderOut:nil];
}
- (void)save:(id)sender {
    NSDictionary *o = [self draft];
    [self.prefs setObject:o forKey:@"OptionsV4"];
    [self.prefs setInteger:[self.time.selectedItem.representedObject integerValue] forKey:@"TimeMode"];
    [self.prefs synchronize];                              // ScreenSaverDefaults only reaches disk when synchronized
    [[RCLiveWeather shared] setCity:[o[@"weather"] isEqual:@"live"] ? o[@"liveCity"] : @""];
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:RCSettingsChanged object:nil userInfo:nil deliverImmediately:YES];
    [self close:NSModalResponseOK];
}
- (void)cancel:(id)sender { [self close:NSModalResponseCancel]; }
- (void)reset:(id)sender { [self show:RCDefaultOptions() time:0]; }
@end

@implementation RooftopCatsView (Settings)
- (BOOL)hasConfigureSheet { return YES; }
- (NSWindow *)configureSheet { return [[RCSettingsController shared] panelForPreferences:self.preferences]; }
- (void)closeSettingsWithResponse:(NSModalResponse)response { [[RCSettingsController shared] close:response]; }
@end
