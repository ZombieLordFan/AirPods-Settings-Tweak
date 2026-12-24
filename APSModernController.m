#import "APS.h"
#import <MediaPlayer/MediaPlayer.h>
#import <AVFoundation/AVFoundation.h>

// Horizontal filled bar, no thumb.
@interface APSVolumeBar : UIControl
@property (nonatomic) CGFloat value;
@end
@implementation APSVolumeBar { UIView *_fill; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = UIColor.tertiarySystemFillColor;
        self.layer.cornerRadius = 14;
        self.clipsToBounds = YES;
        _fill = [UIView new];
        _fill.backgroundColor = UIColor.systemBlueColor;
        _fill.userInteractionEnabled = NO;
        [self addSubview:_fill];
    }
    return self;
}
- (void)setValue:(CGFloat)v { _value = MIN(MAX(v, 0), 1); [self setNeedsLayout]; }
- (void)layoutSubviews {
    [super layoutSubviews];
    _fill.frame = CGRectMake(0, 0, self.bounds.size.width * _value, self.bounds.size.height);
}
- (void)follow:(UITouch *)t {
    self.value = [t locationInView:self].x / MAX(self.bounds.size.width, 1);
    [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (BOOL)beginTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e { [self follow:t]; return YES; }
- (BOOL)continueTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e { [self follow:t]; return YES; }
@end

@interface APSModernController () <UITextFieldDelegate>
@end
@implementation APSModernController {
    NSString *_address;
    UITableView *_table;
    MPVolumeView *_system; // its hidden slider sets the system volume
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

- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }

- (NSArray *)items:(NSInteger)s {
    if (s == 1) return @[@[@"Audio & Routing", @"speaker.wave.3.fill", UIColor.systemRedColor],
                         @[@"Hearing & Health", @"ear", UIColor.systemBlueColor],
                         @[@"Control & Gestures", @"hand.raised.fill", UIColor.systemGrayColor],
                         @[@"Live Translation (Beta)", @"character.bubble.fill", UIColor.systemIndigoColor],
                         @[@"Accessibility", @"figure.wave", UIColor.systemBlueColor]];
    if (s == 2) return @[@[@"Battery", @"battery.100", UIColor.systemGreenColor],
                         @[@"Find My", @"location.fill", UIColor.systemGreenColor],
                         @[@"Privacy", @"lock.fill", UIColor.systemBlueColor]];
    return @[@[@"About AirPods Pro fit", @"info.circle.fill", UIColor.systemGrayColor],
             @[@"Test acoustic seal", @"waveform", UIColor.systemBlueColor]];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 4; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? 2 : [self items:s].count; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Listening Mode" : (s == 3 ? @"Fit & Comfort" : nil);
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 0) return @"Turn on Noise Control in AirPodsSettings to switch modes. Adaptive needs a newer iOS.";
    if (s == 3) return @"The acoustic seal test checks which ear tips fit best. Preview only.";
    return s == 2 ? @"Greyed rows are not built yet." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        UIView *content;
        if (ip.row == 0) {
            BOOL allowed = [[[NSUserDefaults alloc] initWithSuiteName:@"com.local.airpodssettings"] boolForKey:@"noiseControl"];
            UISegmentedControl *m = [[UISegmentedControl alloc] initWithItems:@[@"Transparency", @"Adaptive", @"Noise Cancel"]];
            unsigned mode = [self device].listeningMode;
            m.selectedSegmentIndex = mode == 3 ? 0 : mode == 4 ? 1 : mode == 2 ? 2 : UISegmentedControlNoSegment;
            m.enabled = allowed;
            [m setEnabled:NO forSegmentAtIndex:1];
            [m addTarget:self action:@selector(modeChanged:) forControlEvents:UIControlEventValueChanged];
            content = m;
        } else {
            APSVolumeBar *bar = [APSVolumeBar new];
            bar.value = AVAudioSession.sharedInstance.outputVolume;
            bar.accessibilityLabel = @"Volume";
            [bar addTarget:self action:@selector(volumeChanged:) forControlEvents:UIControlEventValueChanged];
            content = bar;
        }
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:content];
        UILayoutGuide *g = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
            [content.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [content.topAnchor constraintEqualToAnchor:g.topAnchor],
            [content.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
            [content.heightAnchor constraintEqualToConstant:ip.row ? 28 : 34]]];
        return cell;
    }
    NSArray *item = [self items:ip.section][ip.row];
    cell.textLabel.text = item[0];
    cell.textLabel.textColor = UIColor.secondaryLabelColor;
    UIImage *symbol = [[UIImage systemImageNamed:item[1]] imageWithTintColor:UIColor.whiteColor
                                                              renderingMode:UIImageRenderingModeAlwaysOriginal];
    cell.imageView.image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)]
        imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [(UIColor *)item[2] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:7] fill];
            CGSize s = symbol.size;
            CGFloat k = MIN(20 / MAX(s.width, 1), 20 / MAX(s.height, 1));
            [symbol drawInRect:CGRectMake((29 - s.width * k) / 2, (29 - s.height * k) / 2, s.width * k, s.height * k)];
        }];
    return cell;
}

- (void)modeChanged:(UISegmentedControl *)m {
    unsigned mode = m.selectedSegmentIndex == 0 ? 3 : 2;
    BluetoothDevice *d = [self device];
    if ([d respondsToSelector:@selector(setListeningMode:)]) [d setListeningMode:mode];
    // Show what the system reports once it has had time to change.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [self.tableView reloadData];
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
