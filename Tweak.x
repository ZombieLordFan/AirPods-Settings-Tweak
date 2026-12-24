#import "APS.h"
#import <dlfcn.h>

static NSString *const kID = @"APS_AIRPODS";

@interface PSSpecifier : NSObject
+ (instancetype)preferenceSpecifierNamed:(NSString *)n target:(id)t set:(SEL)s get:(SEL)g detail:(Class)d cell:(long long)c edit:(Class)e;
@property (nonatomic, retain) NSString *identifier;
@property (nonatomic, retain) NSString *name;
@property (nonatomic, retain) id userInfo;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

@interface PSUIPrefsListController : UIViewController
- (PSSpecifier *)specifierForID:(NSString *)identifier;
- (long long)indexOfSpecifier:(PSSpecifier *)s;
- (void)insertSpecifier:(PSSpecifier *)s atIndex:(long long)i animated:(BOOL)a;
- (void)removeSpecifier:(PSSpecifier *)s animated:(BOOL)a;
- (void)reloadSpecifier:(PSSpecifier *)s animated:(BOOL)a;
- (void)aps_refresh;
- (void)removeContiguousSpecifiers:(NSArray *)s animated:(BOOL)a;
@end

static BOOL APSEnabled(void) {
    NSUserDefaults *p = [[NSUserDefaults alloc] initWithSuiteName:@"com.local.airpodssettings"];
    id v = [p objectForKey:@"enabled"];
    return v ? [v boolValue] : YES;
}

static BOOL APSFlag(NSString *key, BOOL fallback) {
    NSUserDefaults *p = [[NSUserDefaults alloc] initWithSuiteName:@"com.local.airpodssettings"];
    id v = [p objectForKey:key];
    return v ? [v boolValue] : fallback;
}

@interface NSObject (APSApple)
+ (id)deviceWithDevice:(id)device; // BTSDeviceClassic
@end

// Experimental: open Apple's own AirPods page. It reads the device from
// specifier.userInfo[@"bt-device"] (seen in the iOS 15.6 code). Returns NO if unavailable.
static BOOL APSUseApplePage(PSSpecifier *row, BluetoothDevice *d) {
    if (!APSFlag(@"applePage", NO)) return NO;
    [[NSBundle bundleWithPath:@"/System/Library/PreferenceBundles/BluetoothSettings.bundle"] load];
    Class wrapper = NSClassFromString(@"BTSDeviceClassic");
    Class page = NSClassFromString(@"BTSDeviceConfigController");
    if (!page || ![wrapper respondsToSelector:@selector(deviceWithDevice:)] ||
        ![row respondsToSelector:@selector(setUserInfo:)]) return NO;
    id device = [wrapper deviceWithDevice:d];
    if (!device) return NO;
    row.userInfo = @{@"bt-device": device};
    return YES;
}

static UIImage *APSIcon(void) {
    UIImage *symbol = [UIImage systemImageNamed:@"airpodspro"];
    symbol = [symbol imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    CGRect box = CGRectMake(0, 0, 29, 29);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:box.size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.systemGrayColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:6.5] fill];
        CGSize s = symbol.size;
        CGFloat k = MIN(21 / MAX(s.width, 1), 21 / MAX(s.height, 1));
        [symbol drawInRect:CGRectMake((29 - s.width * k) / 2, (29 - s.height * k) / 2, s.width * k, s.height * k)];
    }];
}

%hook PSUIPrefsListController

%new
- (void)aps_refresh {
    @try {
        PSSpecifier *mine = [self specifierForID:kID];
        BluetoothDevice *d = APSEnabled() ? APSCurrentDevice() : nil;
        if (!d) {
            PSSpecifier *gap = [self specifierForID:@"APS_GAP"];
            NSMutableArray *old = [NSMutableArray array];
            if (mine) [old addObject:mine];
            if (gap) [old addObject:gap];
            if (!old.count) return;
            NSLog(@"[AirPodsSettings] removing %lu row(s)", (unsigned long)old.count);
            if ([self respondsToSelector:@selector(removeContiguousSpecifiers:animated:)])
                [self removeContiguousSpecifiers:old animated:NO];
            else
                for (PSSpecifier *s in old) [self removeSpecifier:s animated:NO];
            return;
        }
        NSString *name = d.name ?: @"AirPods";
        if (mine) {
            [mine setProperty:d.address ?: @"" forKey:@"apsAddress"];
            if (![mine.name isEqualToString:name]) {
                mine.name = name;
                [self reloadSpecifier:mine animated:NO];
            }
            return;
        }
        PSSpecifier *airplane = [self specifierForID:@"AIRPLANE_MODE"];
        if (!airplane) {
            NSLog(@"[AirPodsSettings] AIRPLANE_MODE row not found");
            return;
        }
        // 1 = PSLinkCell
        mine = [NSClassFromString(@"PSSpecifier") preferenceSpecifierNamed:name target:self set:NULL get:NULL detail:(APSFlag(@"modernPage", NO) ? APSModernController.class : APSDetailController.class) cell:1 edit:Nil];
        if (!APSFlag(@"modernPage", NO) && APSUseApplePage(mine, d)) {
            mine = [NSClassFromString(@"PSSpecifier") preferenceSpecifierNamed:name target:self set:NULL get:NULL
                                                                        detail:NSClassFromString(@"BTSDeviceConfigController") cell:1 edit:Nil];
            APSUseApplePage(mine, d);
        }
        mine.identifier = kID;
        [mine setProperty:kID forKey:@"id"];
        [mine setProperty:d.address ?: @"" forKey:@"apsAddress"];
        [mine setProperty:APSIcon() forKey:@"iconImage"];
        [self insertSpecifier:mine atIndex:[self indexOfSpecifier:airplane] animated:YES];
        // An empty group (cell 0) after the row leaves a gap above Airplane Mode.
        PSSpecifier *gap = [NSClassFromString(@"PSSpecifier") preferenceSpecifierNamed:nil target:self set:NULL get:NULL detail:Nil cell:0 edit:Nil];
        gap.identifier = @"APS_GAP";
        [gap setProperty:@"APS_GAP" forKey:@"id"];
        [self insertSpecifier:gap atIndex:[self indexOfSpecifier:airplane] animated:YES];
    } @catch (NSException *e) {
        NSLog(@"[AirPodsSettings] %@", e);
    }
}

// Apple's AirPods page asks its parent for this (crash log 2026-12-23:
// -[BTSDeviceConfigController specifiers] called it on this controller).
// It only compares the answer with a row of the Bluetooth list, so nil is correct here.
%new
- (id)currentSpecifier {
    return nil;
}

%new
- (void)aps_changed:(NSNotification *)note {
    for (NSNumber *delay in @[@0.3, @1.0, @2.0, @4.0, @8.0])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self aps_refresh]; });
}

- (void)viewDidLoad {
    %orig;
    for (NSString *n in @[@"BluetoothDeviceConnectSuccessNotification",
                          @"BluetoothDeviceDisconnectSuccessNotification",
                          @"BluetoothAvailabilityChangedNotification"])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(aps_changed:) name:n object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(aps_changed:)
                                               name:UIApplicationDidBecomeActiveNotification object:nil];
    [self performSelector:@selector(aps_changed:) withObject:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [self aps_refresh];
}

- (void)reloadSpecifiers {
    %orig;
    [self aps_refresh];
}

%end

%ctor {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 15) return;
    if (APSFlag(@"diagnostics", NO)) APSDiagStart();
    dlopen("/System/Library/PrivateFrameworks/PreferencesUI.framework/PreferencesUI", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/BatteryCenter.framework/BatteryCenter", RTLD_NOW);
    Class list = NSClassFromString(@"PSUIPrefsListController");
    SEL needed[] = { @selector(specifierForID:), @selector(indexOfSpecifier:),
                     @selector(insertSpecifier:atIndex:animated:), @selector(removeSpecifier:animated:),
                     @selector(reloadSpecifier:animated:) };
    for (size_t n = 0; n < sizeof(needed) / sizeof(SEL); n++) {
        if (![list instancesRespondToSelector:needed[n]]) {
            NSLog(@"[AirPodsSettings] missing %@, not hooking", NSStringFromSelector(needed[n]));
            return;
        }
    }
    %init;
    APSHooked = YES;
}
