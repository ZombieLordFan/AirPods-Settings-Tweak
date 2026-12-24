#import "APS.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>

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

// Original artwork: earbuds symbol above a drawn charging case.
- (UIView *)header {
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 220)];
    UIImageView *buds = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"airpodspro"]];
    buds.tintColor = UIColor.labelColor;
    buds.contentMode = UIViewContentModeScaleAspectFit;
    UIView *box = [UIView new];
    box.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    box.layer.cornerRadius = 26;
    box.layer.borderWidth = 1;
    box.layer.borderColor = UIColor.separatorColor.CGColor;
    UIView *led = [[UIView alloc] initWithFrame:CGRectMake(43, 24, 6, 6)];
    led.backgroundColor = UIColor.systemGreenColor;
    led.layer.cornerRadius = 3;
    [box addSubview:led];
    UITextField *name = [UITextField new];
    name.text = [self device].name ?: @"AirPods";
    name.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
    name.textAlignment = NSTextAlignmentCenter;
    name.returnKeyType = UIReturnKeyDone;
    name.delegate = self;
    buds.frame = CGRectMake(110, 8, 100, 90);
    box.frame = CGRectMake(114, 96, 92, 70);
    name.frame = CGRectMake(20, 178, 280, 34);
    buds.autoresizingMask = box.autoresizingMask =
        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    for (UIView *v in @[buds, box, name]) [h addSubview:v];
    return h;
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
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Listening Mode" : (s == 1 ? @"Volume" : nil);
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"Turn on Noise Control in AirPodsSettings to switch modes. Adaptive is not available on this iOS." : nil;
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
        cell.textLabel.text = @"Find My";
        cell.imageView.image = [UIImage systemImageNamed:@"location.circle.fill"];
        cell.imageView.tintColor = UIColor.systemGreenColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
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

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 2)
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"findmy://"] options:@{} completionHandler:nil];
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
