#import "APS.h"
#import <dlfcn.h>
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>

@interface NSObject (APSPrivate)
+ (id)preferenceSpecifierNamed:(NSString *)n target:(id)t set:(SEL)s get:(SEL)g detail:(Class)d cell:(long long)c edit:(Class)e;
+ (id)deviceWithDevice:(id)device;
- (void)refreshCellContentsWithSpecifier:(id)specifier;
- (void)setRootController:(id)c;
- (void)setParentController:(id)c;
- (id)rootController;
@end

// Left/Right/Case percentages by name (verified in the 0.9.0 report on iOS 15.6).
static NSDictionary *APSBatteryParts(NSString *deviceName) {
    CFTypeRef (*copy)(int) = dlsym(RTLD_DEFAULT, "IOPSCopyPowerSourcesByType");
    CFArrayRef (*list)(CFTypeRef) = dlsym(RTLD_DEFAULT, "IOPSCopyPowerSourcesList");
    CFDictionaryRef (*describe)(CFTypeRef, CFTypeRef) = dlsym(RTLD_DEFAULT, "IOPSGetPowerSourceDescription");
    if (!copy || !list || !describe) return @{};
    CFTypeRef blob = copy(4);
    if (!blob) return @{};
    NSMutableDictionary *parts = [NSMutableDictionary new];
    for (id source in (NSArray *)CFBridgingRelease(list(blob))) {
        NSDictionary *d = (__bridge NSDictionary *)describe(blob, (__bridge CFTypeRef)source);
        NSString *part = d[@"Part Identifier"], *name = d[@"Name"];
        if (part && d[@"Current Capacity"] && ([part isEqualToString:@"Case"] || [name isEqualToString:deviceName]))
        {
            parts[part] = d[@"Current Capacity"];
            if ([d[@"Is Charging"] boolValue]) parts[[part stringByAppendingString:@"Charging"]] = @YES;
        }
    }
    CFRelease(blob);
    return parts;
}

// The mirror of Settings' own tap sequence for Apple's AirPods page.
static id APSAppleDevice(BluetoothDevice *d) {
    [[NSBundle bundleWithPath:@"/System/Library/PreferenceBundles/BluetoothSettings.bundle"] load];
    Class w = NSClassFromString(@"BTSDeviceClassic");
    return (d && [w respondsToSelector:@selector(deviceWithDevice:)]) ? [w deviceWithDevice:d] : nil;
}

static id APSSpecifierFor(BluetoothDevice *d, Class detail) {
    id device = APSAppleDevice(d);
    Class ps = NSClassFromString(@"PSSpecifier");
    if (!device || !ps) return nil;
    // cell 1 = link (has a chevron), 4 = static text (none, used for the mode control)
    id s = [ps preferenceSpecifierNamed:(detail ? d.name : @"") target:nil set:NULL get:NULL detail:detail cell:(detail ? 1 : 4) edit:Nil];
    [s setValue:@{@"bt-device": device, @"listening-mode": @(d.listeningMode)} forKey:@"userInfo"];
    return s;
}

// Thick translucent volume pill: neutral fill, speaker inside, relative drag.
@interface APSVolumeBar : UIControl
@property (nonatomic) CGFloat value;
@end
@implementation APSVolumeBar { UIView *_fill; UIImageView *_icon; CGFloat _startX, _startValue; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        UIVisualEffectView *glass = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _fill = [UIView new];
        _fill.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.28];
        _icon = [UIImageView new];
        _icon.tintColor = UIColor.labelColor;
        _icon.contentMode = UIViewContentModeCenter;
        for (UIView *v in @[glass, _fill, _icon]) { v.userInteractionEnabled = NO; [self addSubview:v]; }
        self.backgroundColor = UIColor.tertiarySystemFillColor;
        self.layer.cornerRadius = 22;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        self.isAccessibilityElement = YES;
    }
    return self;
}
- (void)setValue:(CGFloat)v {
    _value = MIN(MAX(v, 0), 1);
    _icon.image = [UIImage systemImageNamed:_value == 0 ? @"speaker.slash.fill"
                   : _value < 0.5 ? @"speaker.wave.1.fill" : @"speaker.wave.3.fill"];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _fill.frame = CGRectMake(0, 0, self.bounds.size.width * _value, self.bounds.size.height);
    _icon.frame = CGRectMake(8, 0, 36, self.bounds.size.height);
}
- (BOOL)beginTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e {
    _startX = [t locationInView:self].x;
    _startValue = _value;
    return YES;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e {
    self.value = _startValue + ([t locationInView:self].x - _startX) / MAX(self.bounds.size.width, 1);
    [self sendActionsForControlEvents:UIControlEventValueChanged];
    return YES;
}
@end

@interface APSModernController () @end
@implementation APSModernController {
    NSString *_address;
    UITableView *_table;
    MPVolumeView *_system; // its hidden slider sets and tracks the system volume
    APSVolumeBar *_bar;
    NSTimer *_timer;
    NSDictionary *_battery;
    int _ticks;
    PSViewController *_fitHost;
}
- (void)setSpecifier:(id)specifier {
    [super setSpecifier:specifier];
    _address = [[(id<APSProperties>)specifier propertyForKey:@"apsAddress"] copy];
}
- (BluetoothDevice *)device {
    BluetoothDevice *d = APSCurrentDevice();
    return (!_address || [d.address isEqualToString:_address]) ? d : nil;
}
- (id)currentSpecifier { return nil; } // Apple's AirPods page asks its parent for this
- (UITableView *)tableView {
    if (!_table) {
        _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
        _table.dataSource = self;
        _table.delegate = self;
    }
    return _table;
}
- (void)loadView { self.view = self.tableView; }
- (void)viewDidLoad {
    [super viewDidLoad];
    _system = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 100, 30)];
    [self.view addSubview:_system];
}
- (void)refresh {
    self.title = [self device].name ?: @"AirPods";
    _battery = APSBatteryParts([self device].name);
    self.tableView.tableHeaderView = [self header];
    [self.tableView reloadData];
}

// ---- Header: artwork with battery rings
// Optional own artwork: /var/mobile/AirPodsSettings/buds.png and case.png
- (UIView *)art:(NSString *)file symbol:(NSString *)symbol {
    UIImage *own = [UIImage imageWithContentsOfFile:[@"/var/mobile/AirPodsSettings/" stringByAppendingString:file]];
    UIImageView *v = [[UIImageView alloc] initWithImage:own ?: [UIImage systemImageNamed:symbol]];
    v.tintColor = UIColor.labelColor;
    v.contentMode = UIViewContentModeScaleAspectFit;
    [v.widthAnchor constraintEqualToConstant:120].active = YES;
    [v.heightAnchor constraintEqualToConstant:90].active = YES;
    return v;
}
- (UIView *)ring:(NSNumber *)level charging:(BOOL)charging {
    UIView *v = [UIView new];
    [v.widthAnchor constraintEqualToConstant:34].active = YES;
    [v.heightAnchor constraintEqualToConstant:34].active = YES;
    UIColor *colour = level.intValue <= 20 && !charging ? UIColor.systemRedColor : UIColor.systemGreenColor;
    CAShapeLayer *l = [CAShapeLayer layer];
    l.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(17, 17) radius:15
                                        startAngle:-M_PI_2 endAngle:3 * M_PI_2 clockwise:YES].CGPath;
    l.fillColor = UIColor.clearColor.CGColor;
    l.strokeColor = colour.CGColor;
    l.lineWidth = 3;
    l.lineCap = kCALineCapRound;
    l.strokeEnd = level.doubleValue / 100 * 0.92;
    [v.layer addSublayer:l];
    if (charging) {
        UIImageView *bolt = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"bolt.fill"]];
        bolt.tintColor = colour;
        bolt.contentMode = UIViewContentModeScaleAspectFit;
        bolt.frame = CGRectMake(9, 8, 16, 18);
        [v addSubview:bolt];
    }
    return v;
}
- (UIView *)column:(UIView *)art level:(NSNumber *)level charging:(BOOL)charging text:(NSString *)text {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14];
    label.textColor = UIColor.secondaryLabelColor;
    UIStackView *c = [[UIStackView alloc] initWithArrangedSubviews:@[art, [self ring:level charging:charging], label]];
    c.axis = UILayoutConstraintAxisVertical;
    c.alignment = UIStackViewAlignmentCenter;
    c.spacing = 10;
    return c;
}
- (UIView *)header {
    NSNumber *l = _battery[@"Left"], *r = _battery[@"Right"], *box = _battery[@"Case"];
    NSNumber *low = (l && r) ? (l.intValue < r.intValue ? l : r) : (l ?: r);
    NSString *buds = (l && r && ![l isEqual:r]) ? [NSString stringWithFormat:@"L %@%%  R %@%%", l, r]
                   : (low ? [NSString stringWithFormat:@"%@%%", low] : @"\u2013");
    BOOL budCharging = _battery[@"LeftCharging"] || _battery[@"RightCharging"];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self column:[self art:@"buds.png" symbol:@"airpodspro"] level:low charging:budCharging text:buds]]];
    // Like iOS: the case is only shown while it is reporting a level.
    if (box)
        [row addArrangedSubview:[self column:[self art:@"case.png" symbol:@"airpodspro.chargingcase.wireless.fill"]
                                       level:box charging:_battery[@"CaseCharging"] != nil
                                        text:[NSString stringWithFormat:@"%@%%", box]]];
    row.distribution = UIStackViewDistributionFillEqually;
    row.frame = CGRectMake(20, 12, 280, 164);
    row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 184)];
    [h addSubview:row];
    return h;
}

- (void)syncVolume {
    UISlider *s = [self systemSlider];
    if (s && !_bar.isTracking) _bar.value = s.value;
    if (++_ticks % 20) return; // battery every 5 s
    NSDictionary *now = APSBatteryParts([self device].name);
    if (![now isEqual:_battery]) [self refresh];
}
- (UISlider *)systemSlider {
    for (UIView *v in _system.subviews)
        if ([v isKindOfClass:UISlider.class]) return (UISlider *)v;
    return nil;
}
- (void)volumeChanged:(APSVolumeBar *)bar {
    UISlider *s = [self systemSlider];
    s.value = bar.value;
    [s sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    [_timer invalidate];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { [weakSelf syncVolume]; }];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}

// ---- Listening Mode pill
- (UIView *)modeBar {
    UIView *v = [UIView new];
    UIView *track = [UIView new];
    track.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    track.layer.cornerRadius = 26;
    track.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *row = [UIStackView new];
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentTop;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:track];
    [v addSubview:row];
    unsigned current = [self device].listeningMode;
    for (NSArray *item in @[@[@"Transparency", @"person.wave.2.fill", @3], @[@"Adaptive", @"sparkles", @4],
                            @[@"Noise\nCancellation", @"person.crop.circle.fill", @2]]) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = [item[2] integerValue];
        b.accessibilityLabel = item[0];
        b.tintColor = UIColor.labelColor;
        b.layer.cornerRadius = 22;
        if (current == b.tag) b.backgroundColor = UIColor.systemGray3Color;
        [b setImage:[UIImage systemImageNamed:item[1]] forState:UIControlStateNormal];
        [b addTarget:self action:@selector(modeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [b.widthAnchor constraintEqualToConstant:80].active = YES;
        [b.heightAnchor constraintEqualToConstant:44].active = YES;
        UILabel *l = [UILabel new];
        l.text = item[0];
        l.numberOfLines = 2;
        l.textAlignment = NSTextAlignmentCenter;
        l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        UIStackView *c = [[UIStackView alloc] initWithArrangedSubviews:@[b, l]];
        c.axis = UILayoutConstraintAxisVertical;
        c.alignment = UIStackViewAlignmentCenter;
        c.spacing = 8;
        [row addArrangedSubview:c];
    }
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:v.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:v.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:v.topAnchor constant:4],
        [row.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
        [track.leadingAnchor constraintEqualToAnchor:v.leadingAnchor],
        [track.trailingAnchor constraintEqualToAnchor:v.trailingAnchor],
        [track.topAnchor constraintEqualToAnchor:v.topAnchor],
        [track.heightAnchor constraintEqualToConstant:52]]];
    return v;
}
- (void)modeTapped:(UIButton *)b {
    if (b.tag == 4) { [self note:@"Adaptive is not available on this iOS version."]; return; }
    BluetoothDevice *d = [self device];
    if (![d respondsToSelector:@selector(setListeningMode:)]) return;
    [d setListeningMode:(unsigned)b.tag];
    [self waitForMode:(unsigned)b.tag tries:40];
}
- (void)waitForMode:(unsigned)mode tries:(int)tries {
    if ([self device].listeningMode == mode || tries == 0) { [self.tableView reloadData]; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        [self waitForMode:mode tries:tries - 1];
    });
}
- (void)note:(NSString *)text {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// ---- Rows: title, symbol, colour, destination ("apple", "rename", "none" or a URL)
- (NSArray *)rows:(NSInteger)s {
    if (s == 0) return @[@[@"Name", @"", UIColor.clearColor, @"rename"]];
    if (s == 3) return @[@[@"Audio & Routing", @"speaker.wave.3.fill", UIColor.systemRedColor, @"apple"],
                         @[@"Hearing Health", @"ear.fill", UIColor.systemBlueColor, @"x-apple-health://"],
                         @[@"Controls & Gestures", @"hand.tap.fill", UIColor.systemGrayColor, @"apple"],
                         @[@"Live Translation (Beta)", @"character.bubble.fill", UIColor.systemTealColor, @"none"],
                         @[@"Accessibility", @"figure.wave", UIColor.systemBlueColor, @"prefs:root=ACCESSIBILITY"]];
    if (s == 4) return @[@[@"Battery", @"battery.100", UIColor.systemGreenColor, @"prefs:root=BATTERY_USAGE"],
                         @[@"Find My", @"location.circle.fill", UIColor.systemGreenColor, @"findmy://"],
                         @[@"Privacy", @"hand.raised.fill", UIColor.systemBlueColor, @"prefs:root=Privacy"]];
    return @[@[@"About AirPods Pro fit", @"info.circle.fill", UIColor.systemGrayColor, @"fit"],
             @[@"Test acoustic seal", @"waveform", UIColor.systemBlueColor, @"fit"]];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 6; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return (s == 1 || s == 2) ? 1 : [self rows:s].count;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? @"Listening Mode" : (s == 2 ? @"Volume" : (s == 5 ? @"Fit & Comfort" : nil));
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 5 ? @"The acoustic seal test checks which ear tips give the best fit." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (ip.section == 1 || ip.section == 2) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = UIColor.clearColor;
        UIView *content;
        if (ip.section == 1) content = [self modeBar];
        else {
            _bar = [APSVolumeBar new];
            UISlider *s = [self systemSlider];
            _bar.value = s ? s.value : AVAudioSession.sharedInstance.outputVolume;
            _bar.accessibilityLabel = @"Volume";
            [_bar addTarget:self action:@selector(volumeChanged:) forControlEvents:UIControlEventValueChanged];
            [_bar.heightAnchor constraintEqualToConstant:44].active = YES;
            content = _bar;
        }
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:content];
        [NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
            [content.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
            [content.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
            [content.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor]]];
        return cell;
    }
    NSArray *row = [self rows:ip.section][ip.row];
    cell.textLabel.text = row[0];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (ip.section == 0) { cell.detailTextLabel.text = [self device].name; return cell; }
    cell.imageView.image = [UIImage systemImageNamed:row[1]];
    cell.imageView.tintColor = row[2];
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([row[3] isEqualToString:@"findmy://"] && [UIImage respondsToSelector:sel]) {
        UIImage *(*get)(id, SEL, NSString *, int, CGFloat) = (void *)[UIImage methodForSelector:sel];
        cell.imageView.image = get(UIImage.class, sel, @"com.apple.findmy", 0, UIScreen.mainScreen.scale) ?: cell.imageView.image;
    }
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 || ip.section == 2) return;
    NSString *to = [self rows:ip.section][ip.row][3];
    if ([to isEqualToString:@"rename"]) [self rename];
    else if ([to isEqualToString:@"none"]) [self note:@"Live Translation needs a much newer iOS and iPhone software."];
    else if ([to isEqualToString:@"apple"]) [self openApplePage];
    else if ([to isEqualToString:@"fit"]) [self openFitTest];
    else [UIApplication.sharedApplication openURL:[NSURL URLWithString:to] options:@{} completionHandler:nil];
}
- (void)rename {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Name" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = [self device].name; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *name = weakAlert.textFields.firstObject.text;
        BluetoothDevice *d = [self device];
        if (name.length && [d respondsToSelector:@selector(setUserName:)]) [d setUserName:name];
        [self refresh];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
// Apple's presentFitTestController: only needs the page's specifier (bt-device).
// The page is attached as a hidden child so it can present the test over ours.
- (void)openFitTest {
    BluetoothDevice *d = [self device];
    APSAppleDevice(d);
    Class page = NSClassFromString(@"BTSDeviceConfigController");
    id spec = APSSpecifierFor(d, page);
    SEL present = NSSelectorFromString(@"presentFitTestController:");
    if (!spec || ![page instancesRespondToSelector:present]) { [self note:@"The seal test is unavailable."]; return; }
    if (!_fitHost) {
        PSViewController *vc = [page new];
        [(id)vc setRootController:[(id)self rootController]];
        [(id)vc setParentController:self];
        [vc setSpecifier:spec];
        [self addChildViewController:vc];
        vc.view.frame = CGRectZero;
        vc.view.hidden = YES;
        [self.view addSubview:vc.view];
        [vc didMoveToParentViewController:self];
        _fitHost = vc;
    }
    [_fitHost setSpecifier:spec];
    void (*call)(id, SEL, id) = (void *)[_fitHost methodForSelector:present];
    call(_fitHost, present, nil);
}
- (void)openApplePage {
    BluetoothDevice *d = [self device];
    APSAppleDevice(d); // loads Apple's bundle
    Class page = NSClassFromString(@"BTSDeviceConfigController");
    id spec = APSSpecifierFor(d, page);
    if (!page || !spec) { [self note:@"Apple's AirPods page is unavailable."]; return; }
    PSViewController *vc = [page new];
    [(id)vc setRootController:[(id)self rootController]];
    [(id)vc setParentController:self];
    [vc setSpecifier:spec];
    [self.navigationController pushViewController:vc animated:YES];
}
@end
