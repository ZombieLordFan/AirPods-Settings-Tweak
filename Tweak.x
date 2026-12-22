#import "APS.h"
#import <dlfcn.h>

static NSString *const kID = @"APS_AIRPODS";

@interface PSSpecifier : NSObject
+ (instancetype)preferenceSpecifierNamed:(NSString *)n target:(id)t set:(SEL)s get:(SEL)g detail:(Class)d cell:(long long)c edit:(Class)e;
@property (nonatomic, retain) NSString *identifier;
@property (nonatomic, retain) NSString *name;
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
@end

@interface PSUIPrefsListController : UIViewController
- (PSSpecifier *)specifierForID:(NSString *)identifier;
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)ip;
- (long long)indexOfSpecifier:(PSSpecifier *)s;
- (void)insertSpecifier:(PSSpecifier *)s atIndex:(long long)i animated:(BOOL)a;
- (void)removeSpecifier:(PSSpecifier *)s animated:(BOOL)a;
- (void)reloadSpecifier:(PSSpecifier *)s animated:(BOOL)a;
- (void)aps_refresh;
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
        BluetoothDevice *d = (APSEnabled() && APSFlag(@"insertRow", NO)) ? APSCurrentDevice() : nil;
        if (!d) {
            if (mine) [self removeSpecifier:mine animated:YES];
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
        mine = [NSClassFromString(@"PSSpecifier") preferenceSpecifierNamed:name target:self set:NULL get:NULL detail:Nil cell:1 edit:Nil];
        mine.identifier = kID;
        [mine setProperty:kID forKey:@"id"];
        [mine setProperty:d.address ?: @"" forKey:@"apsAddress"];
        [mine setProperty:APSIcon() forKey:@"iconImage"];
        [self insertSpecifier:mine atIndex:[self indexOfSpecifier:airplane] animated:YES];
    } @catch (NSException *e) {
        NSLog(@"[AirPodsSettings] %@", e);
    }
}

%new
- (void)aps_changed:(NSNotification *)note {
    for (NSNumber *delay in @[@0.3, @2.0])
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

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    PSSpecifier *s = [self specifierAtIndexPath:ip];
    if (![s.identifier isEqualToString:kID]) {
        %orig;
        return;
    }
    [tv deselectRowAtIndexPath:ip animated:YES];
    APSDetailController *vc = [[APSDetailController alloc] initWithAddress:[s propertyForKey:@"apsAddress"]];
    [self.navigationController pushViewController:vc animated:YES];
}
%end

%ctor {
    // Switched off: install no hooks at all (takes effect when Settings restarts).
    if (!APSEnabled()) return;
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion != 15) return;
    if (APSFlag(@"diagnostics", YES)) APSDiagStart();
    dlopen("/System/Library/PrivateFrameworks/PreferencesUI.framework/PreferencesUI", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/BluetoothManager.framework/BluetoothManager", RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/BatteryCenter.framework/BatteryCenter", RTLD_NOW);
    Class list = NSClassFromString(@"PSUIPrefsListController");
    SEL needed[] = { @selector(specifierForID:), @selector(specifierAtIndexPath:), @selector(indexOfSpecifier:),
                     @selector(insertSpecifier:atIndex:animated:), @selector(removeSpecifier:animated:),
                     @selector(reloadSpecifier:animated:), @selector(tableView:didSelectRowAtIndexPath:) };
    for (size_t n = 0; n < sizeof(needed) / sizeof(SEL); n++) {
        if (![list instancesRespondToSelector:needed[n]]) {
            NSLog(@"[AirPodsSettings] missing %@, not hooking", NSStringFromSelector(needed[n]));
            return;
        }
    }
    %init;
    APSHooked = YES;
}
