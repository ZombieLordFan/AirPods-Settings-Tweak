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
            parts[part] = d[@"Current Capacity"];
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

@interface APSModernController () <UITextFieldDelegate>
@end
@implementation APSModernController {
    NSString *_address;
    UITableView *_table;
    MPVolumeView *_system; // its hidden slider sets and tracks the system volume
    APSVolumeBar *_bar;
    NSTimer *_timer;
    NSDictionary *_battery;
    NSArray<UILabel *> *_levels;
    int _ticks;
}

- (void)setSpecifier:(id)specifier {
    [super setSpecifier:specifier];
    _address = [[(id<APSProperties>)specifier propertyForKey:@"apsAddress"] copy];
}

- (BluetoothDevice *)device {
    BluetoothDevice *d = APSCurrentDevice();
    return (!_address || [d.address isEqualToString:_address]) ? d : nil;
}

- (UITableView *)tableView {
    if (!_table) {
        _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
        _table.dataSource = self;
        _table.delegate = self;
        _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    }
    return _table;
}

- (void)loadView { self.view = self.tableView; }

- (void)viewDidLoad {
    [super viewDidLoad];
    _system = [[MPVolumeView alloc] initWithFrame:CGRectMake(-1000, -1000, 100, 30)];
    [self.view addSubview:_system];
    self.tableView.tableHeaderView = [self header];
}

// Pairing-popup layout: left, right and case with their levels, then the name.
- (UIView *)header {
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 200)];
    UIStackView *row = [[UIStackView alloc] initWithFrame:CGRectMake(20, 12, 280, 130)];
    row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    row.distribution = UIStackViewDistributionFillEqually;
    NSMutableArray *labels = [NSMutableArray new];
    for (NSString *symbol in @[@"airpodpro.left", @"airpodpro.right", @""]) {
        UIView *art;
        if (symbol.length) {
            UIImageView *bud = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
            bud.tintColor = UIColor.labelColor;
            bud.contentMode = UIViewContentModeScaleAspectFit;
            art = bud;
        } else {
            art = [UIView new];
            UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 18, 76, 60)];
            box.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
            box.layer.cornerRadius = 22;
            box.layer.borderWidth = 1;
            box.layer.borderColor = UIColor.separatorColor.CGColor;
            UIView *led = [[UIView alloc] initWithFrame:CGRectMake(35, 22, 6, 6)];
            led.backgroundColor = UIColor.systemGreenColor;
            led.layer.cornerRadius = 3;
            [box addSubview:led];
            [art addSubview:box];
        }
        [art.widthAnchor constraintEqualToConstant:76].active = YES;
        [art.heightAnchor constraintEqualToConstant:96].active = YES;
        UILabel *level = [UILabel new];
        level.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        level.textAlignment = NSTextAlignmentCenter;
        [labels addObject:level];
        UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[art, level]];
        column.axis = UILayoutConstraintAxisVertical;
        column.alignment = UIStackViewAlignmentCenter;
        column.spacing = 6;
        [row addArrangedSubview:column];
    }
    _levels = labels;
    [self showBattery];
    UITextField *name = [[UITextField alloc] initWithFrame:CGRectMake(20, 154, 280, 34)];
    name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    name.text = [self device].name ?: @"AirPods";
    name.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
    name.textAlignment = NSTextAlignmentCenter;
    name.returnKeyType = UIReturnKeyDone;
    name.delegate = self;
    [h addSubview:row];
    [h addSubview:name];
    return h;
}

- (void)showBattery {
    NSArray *keys = @[@"Left", @"Right", @"Case"], *titles = @[@"L", @"R", @"Case"];
    for (NSUInteger i = 0; i < _levels.count; i++) {
        NSNumber *n = _battery[keys[i]];
        _levels[i].text = n ? [NSString stringWithFormat:@"%@ %@%%", titles[i], n]
                            : [NSString stringWithFormat:@"%@ \u2013", titles[i]];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }
- (void)textFieldDidEndEditing:(UITextField *)f {
    BluetoothDevice *d = [self device];
    if (f.text.length && ![f.text isEqualToString:d.name] && [d respondsToSelector:@selector(setUserName:)])
        [d setUserName:f.text];
}

- (UISlider *)systemSlider {
    for (UIView *v in _system.subviews)
        if ([v isKindOfClass:UISlider.class]) return (UISlider *)v;
    return nil;
}

// Follows volume buttons and AirPods changes while the page is on screen.
- (void)syncVolume {
    UISlider *s = [self systemSlider];
    if (s && !_bar.isTracking) _bar.value = s.value;
    if (++_ticks % 20) return; // battery every 5 s
    NSDictionary *now = APSBatteryParts([self device].name);
    if (![now isEqual:_battery]) {
        _battery = now;
        [self showBattery];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _battery = APSBatteryParts([self device].name);
    [self showBattery];
    [self.tableView reloadData];
    [_timer invalidate];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { [weakSelf syncVolume]; }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}

// Apple's AirPods page asks its parent for this.
- (id)currentSpecifier { return nil; }

- (NSArray *)links {
    return @[@[@"Audio & Controls", @"speaker.wave.3.fill", @""],
             @[@"Test acoustic seal", @"waveform", @""],
             @[@"Accessibility", @"figure.wave", @"prefs:root=ACCESSIBILITY"],
             @[@"Privacy", @"hand.raised.fill", @"prefs:root=Privacy"],
             @[@"Find My", @"location.circle.fill", @"findmy://"]];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 2 ? [self links].count : 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Listening Mode" : (s == 1 ? @"Volume" : nil);
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 2 ? @"Audio & Controls and the seal test open Apple's AirPods page." : nil;
}

// Coloured Settings-style squares; Find My uses the app's own icon from this iPhone.
- (UIImage *)iconFor:(NSArray *)link {
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([link[2] isEqualToString:@"findmy://"] && [UIImage respondsToSelector:sel]) {
        UIImage *(*get)(id, SEL, NSString *, int, CGFloat) = (void *)[UIImage methodForSelector:sel];
        UIImage *app = get(UIImage.class, sel, @"com.apple.findmy", 0, UIScreen.mainScreen.scale);
        if (app) return app;
    }
    UIColor *colour = @{@"speaker.wave.3.fill": UIColor.systemRedColor, @"waveform": UIColor.systemTealColor,
                        @"figure.wave": UIColor.systemBlueColor, @"hand.raised.fill": UIColor.systemBlueColor}[link[1]]
                      ?: UIColor.systemGreenColor;
    UIImage *symbol = [[UIImage systemImageNamed:link[1]] imageWithTintColor:UIColor.whiteColor
                                                              renderingMode:UIImageRenderingModeAlwaysOriginal];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)]
        imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [colour setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:7] fill];
            CGSize z = symbol.size;
            CGFloat k = MIN(20 / MAX(z.width, 1), 20 / MAX(z.height, 1));
            [symbol drawInRect:CGRectMake((29 - z.width * k) / 2, (29 - z.height * k) / 2, z.width * k, z.height * k)];
        }];
}

- (UIView *)modeButtons {
    BOOL allowed = [[[NSUserDefaults alloc] initWithSuiteName:@"com.local.airpodssettings"] boolForKey:@"noiseControl"];
    unsigned current = [self device].listeningMode;
    UIStackView *row = [UIStackView new];
    row.distribution = UIStackViewDistributionFillEqually;
    row.alignment = UIStackViewAlignmentTop;
    NSArray *items = @[@[@"Noise Cancellation", @"person.crop.circle.fill", @2],
                       @[@"Transparency", @"person.wave.2.fill", @3],
                       @[@"Adaptive", @"sparkles", @4]];
    for (NSArray *item in items) {
        unsigned mode = [item[2] unsignedIntValue];
        BOOL on = current == mode;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = mode;
        b.enabled = allowed && mode != 4;
        b.alpha = mode == 4 ? 0.4 : 1;
        b.accessibilityLabel = item[0];
        b.backgroundColor = on ? UIColor.systemBlueColor : UIColor.tertiarySystemFillColor;
        b.tintColor = on ? UIColor.whiteColor : UIColor.labelColor;
        b.layer.cornerRadius = 30;
        [b setImage:[UIImage systemImageNamed:item[1]] forState:UIControlStateNormal];
        [b addTarget:self action:@selector(modeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [b.widthAnchor constraintEqualToConstant:60].active = YES;
        [b.heightAnchor constraintEqualToConstant:60].active = YES;
        UILabel *l = [UILabel new];
        l.text = item[0];
        l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption2];
        l.textAlignment = NSTextAlignmentCenter;
        l.numberOfLines = 2;
        UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[b, l]];
        column.axis = UILayoutConstraintAxisVertical;
        column.alignment = UIStackViewAlignmentCenter;
        column.spacing = 6;
        [row addArrangedSubview:column];
    }
    return row;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (ip.section == 2) {
        NSArray *link = [self links][ip.row];
        cell.textLabel.text = link[0];
        cell.imageView.image = [self iconFor:link];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (ip.section == 0) {
        // Apple's own control, with our buttons as the fallback.
        Class apple;
        id spec = APSSpecifierFor([self device], Nil);
        apple = NSClassFromString(@"BTAccessoryListeningModeControl");
        if (spec && apple) {
            UITableViewCell *c = [[apple alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            if ([c respondsToSelector:@selector(refreshCellContentsWithSpecifier:)]) {
                [c refreshCellContentsWithSpecifier:spec];
                // The generic cell text was drawn over the mode buttons.
                c.textLabel.text = nil;
                c.detailTextLabel.text = nil;
                c.imageView.image = nil;
                c.accessoryType = UITableViewCellAccessoryNone;
                c.accessoryView = nil;
                c.selectionStyle = UITableViewCellSelectionStyleNone;
                return c;
            }
        }
    }
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *content;
    if (ip.section == 0) {
        content = [self modeButtons];
    } else {
        _bar = [APSVolumeBar new];
        _bar.value = AVAudioSession.sharedInstance.outputVolume;
        _bar.accessibilityLabel = @"Volume";
        [_bar addTarget:self action:@selector(volumeChanged:) forControlEvents:UIControlEventValueChanged];
        [_bar.heightAnchor constraintEqualToConstant:44].active = YES;
        content = _bar;
    }
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:content];
    UILayoutGuide *g = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [content.topAnchor constraintEqualToAnchor:g.topAnchor],
        [content.bottomAnchor constraintEqualToAnchor:g.bottomAnchor]]];
    return cell;
}

- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 ? 110 : UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2) return;
    NSString *url = [self links][ip.row][2];
    if (url.length) {
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:nil];
        return;
    }
    BluetoothDevice *d = [self device];
    APSAppleDevice(d); // loads Apple's bundle
    Class page = NSClassFromString(@"BTSDeviceConfigController");
    id spec = APSSpecifierFor(d, page);
    if (!page || !spec) return;
    PSViewController *vc = [page new];
    [(id)vc setRootController:[(id)self rootController]];
    [(id)vc setParentController:self];
    [vc setSpecifier:spec];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)modeTapped:(UIButton *)b {
    BluetoothDevice *d = [self device];
    if (![d respondsToSelector:@selector(setListeningMode:)]) return;
    [d setListeningMode:(unsigned)b.tag];
    [self waitForMode:(unsigned)b.tag tries:40];
}

// Redraw as soon as the system reports the new mode (checks every 0.1 s).
- (void)waitForMode:(unsigned)mode tries:(int)tries {
    if ([self device].listeningMode == mode || tries == 0) { [self.tableView reloadData]; return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        [self waitForMode:mode tries:tries - 1];
    });
}

- (void)volumeChanged:(APSVolumeBar *)bar {
    for (UIView *v in _system.subviews)
        if ([v isKindOfClass:UISlider.class]) {
            ((UISlider *)v).value = bar.value;
            [(UISlider *)v sendActionsForControlEvents:UIControlEventValueChanged];
        }
}
@end
