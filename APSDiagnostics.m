#import "APS.h"
#import <dlfcn.h>

static id APSBatteryController; // kept alive so it has time to fill its list

static void APSBatteryStart(void) {
    Class bc = NSClassFromString(@"BCBatteryDeviceController");
    if (bc && ![bc respondsToSelector:@selector(sharedInstance)]) APSBatteryController = [bc new];
}

static void APSBatteryProbe(NSMutableString *r) {
    if ([APSBatteryController respondsToSelector:@selector(connectedDevices)]) {
        NSArray *list = [APSBatteryController connectedDevices];
        [r appendFormat:@"Own battery controller: %lu entries\n", (unsigned long)list.count];
        for (id b in list) {
            @try { [r appendFormat:@"  %@: %@%%, part %@\n", [b valueForKey:@"name"],
                                   [b valueForKey:@"percentCharge"], [b valueForKey:@"parts"]]; }
            @catch (NSException *e) { [r appendString:@"  unreadable entry\n"]; }
        }
    }
    CFTypeRef (*copy)(int) = dlsym(RTLD_DEFAULT, "IOPSCopyPowerSourcesByType");
    CFArrayRef (*names)(CFTypeRef) = dlsym(RTLD_DEFAULT, "IOPSCopyPowerSourcesList");
    CFDictionaryRef (*describe)(CFTypeRef, CFTypeRef) = dlsym(RTLD_DEFAULT, "IOPSGetPowerSourceDescription");
    if (!copy || !names || !describe) { [r appendString:@"Power sources: unavailable\n"]; return; }
    CFTypeRef blob = copy(4); // accessories (value from memory, unverified)
    if (!blob) { [r appendString:@"Power sources: none\n"]; return; }
    NSArray *list = CFBridgingRelease(names(blob));
    [r appendFormat:@"Power sources: %lu\n", (unsigned long)list.count];
    for (id source in list) {
        NSDictionary *d = (__bridge NSDictionary *)describe(blob, (__bridge CFTypeRef)source);
        [r appendFormat:@"  %@: %@, part %@\n", d[@"Name"], d[@"Current Capacity"], d[@"Part Identifier"]];
    }
    CFRelease(blob);
}

BOOL APSHooked = NO;

static void APSFind(UIViewController *vc, Class cls, UIViewController **out) {
    if (*out || !vc) return;
    if (cls && [vc isKindOfClass:cls]) { *out = vc; return; }
    for (UIViewController *c in vc.childViewControllers) APSFind(c, cls, out);
}

static void APSReport(void) {
    NSMutableString *r = [NSMutableString stringWithFormat:@"AirPodsSettings 0.13.0 loaded\niOS %@\nHooks installed: %d\n",
                          UIDevice.currentDevice.systemVersion, APSHooked];
    UIViewController *top = nil, *list = nil;
    Class cls = NSClassFromString(@"PSUIPrefsListController");
    [r appendFormat:@"Settings class found: %d\n", cls != nil];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (w.isKeyWindow) top = w.rootViewController;
            APSFind(w.rootViewController, cls, &list);
        }
    }
    [r appendFormat:@"Main list found: %d\n", list != nil];
    @try {
        if ([list respondsToSelector:@selector(specifiers)]) {
            NSArray *specs = [list valueForKey:@"specifiers"];
            NSArray *ids = [specs valueForKey:@"identifier"];
            NSUInteger i = [ids indexOfObject:@"AIRPLANE_MODE"];
            [r appendFormat:@"AIRPLANE_MODE index: %@\n", i == NSNotFound ? @"NOT FOUND" : @(i)];
            if (i == NSNotFound)
                [r appendFormat:@"First IDs: %@\n", [ids subarrayWithRange:NSMakeRange(0, MIN(ids.count, 12))]];
            [r appendFormat:@"AirPods row present: %d\n", [ids containsObject:@"APS_AIRPODS"]];
        }
        Class bm = NSClassFromString(@"BluetoothManager");
        NSArray *devices = nil;
        if ([bm respondsToSelector:@selector(sharedInstance)]) {
            BluetoothManager *m = [bm sharedInstance];
            if ([m respondsToSelector:@selector(connectedDevices)]) devices = [m connectedDevices];
        }
        [r appendFormat:@"Bluetooth class: %d\nConnected devices: %lu\n", bm != nil, (unsigned long)devices.count];
        for (BluetoothDevice *d in devices) {
            if (![d respondsToSelector:@selector(productId)] || ![d respondsToSelector:@selector(name)]) continue;
            [r appendFormat:@"- %@, product 0x%04X\n", d.name, d.productId];
        }
        for (BluetoothDevice *d in devices)
            if ([d respondsToSelector:@selector(batteryLevel)])
                [r appendFormat:@"Bluetooth battery value: %d\n", d.batteryLevel];
        for (BluetoothDevice *d in devices) {
            if (![d respondsToSelector:@selector(batteryStatus:)]) continue;
            APSBattery raw = {{0}};
            BOOL ok = [d batteryStatus:&raw];
            [r appendFormat:@"Raw battery: ok %d, bytes %d %d %d %d %d\n", ok,
                            raw.b[0], raw.b[1], raw.b[2], raw.b[3], raw.b[4]];
        }
        // Battery service, as far as Settings can see it
        Class bc = NSClassFromString(@"BCBatteryDeviceController");
        BOOL shared = [bc respondsToSelector:@selector(sharedInstance)];
        [r appendFormat:@"Battery class: %d, shared: %d\n", bc != nil, shared];
        if (shared) {
            BCBatteryDeviceController *c = [bc sharedInstance];
            BOOL lists = [c respondsToSelector:@selector(connectedDevices)];
            NSArray *entries = lists ? [c connectedDevices] : nil;
            [r appendFormat:@"Battery list: %d, entries: %lu\n", lists, (unsigned long)entries.count];
            for (BCBatteryDevice *b in entries)
                if ([b respondsToSelector:@selector(name)] && [b respondsToSelector:@selector(percentCharge)])
                    [r appendFormat:@"  %@: %ld%%\n", b.name, (long)b.percentCharge];
        }
        APSBatteryProbe(r);
        NSString *root = @"/var/MobileAsset/AssetsV2/com_apple_MobileAsset_SharingDeviceAssets";
        NSArray *files = [NSFileManager.defaultManager subpathsOfDirectoryAtPath:root error:nil];
        NSArray *art = [files filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:
            @"pathExtension IN {'mov', 'mp4', 'png', 'heic', 'car'}"]];
        [r appendFormat:@"Device asset files: %lu, pictures: %lu\n", (unsigned long)files.count, (unsigned long)art.count];
        for (NSString *f in [art subarrayWithRange:NSMakeRange(0, MIN(art.count, 40))]) [r appendFormat:@"  %@\n", f];
        BluetoothDevice *match = APSCurrentDevice();
        [r appendFormat:@"Matched as AirPods: %@\n", match ? @"YES" : @"NO"];
    } @catch (NSException *e) {
        [r appendFormat:@"Exception: %@\n", e.reason];
    }
    NSLog(@"[AirPodsSettings] %@", r);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"AirPodsSettings report" message:r
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Copy" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIPasteboard.generalPasteboard.string = r;
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Close" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:a animated:YES completion:nil];
}

void APSDiagStart(void) {
    static BOOL shown = NO;
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (shown) return;
        shown = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ APSBatteryStart(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ APSReport(); });
    }];
}
