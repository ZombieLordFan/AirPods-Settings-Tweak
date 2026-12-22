#import "APS.h"

// Apple/Beats-family product IDs for AirPods only. PodsGrant may translate
// newer IDs into older ones, so the ID is used for filtering, not for naming.
static BOOL APSIsAirPods(BluetoothDevice *d) {
    if (![d respondsToSelector:@selector(productId)]) return NO;
    switch ([d productId]) {
        case 0x2002: case 0x200F: case 0x2013: case 0x2019: case 0x201B:
        case 0x200E: case 0x2014: case 0x2024: case 0x2027:
        case 0x200A: case 0x201F: return YES;
        default: return [d respondsToSelector:@selector(name)] && [d.name containsString:@"AirPods"];
    }
}

BluetoothDevice *APSCurrentDevice(void) {
    Class cls = NSClassFromString(@"BluetoothManager");
    if (![cls respondsToSelector:@selector(sharedInstance)]) return nil;
    BluetoothManager *m = [cls sharedInstance];
    if (![m respondsToSelector:@selector(connectedDevices)]) return nil;
    for (BluetoothDevice *d in [m connectedDevices])
        if ([d respondsToSelector:@selector(address)] && [d respondsToSelector:@selector(name)] && APSIsAirPods(d)) return d;
    return nil;
}

@implementation APSDetailController {
    NSString *_address;
    NSArray<NSArray<NSString *> *> *_rows;
    unsigned _mode;
    BOOL _canWrite;
    NSTimer *_timer;
}

- (instancetype)initWithAddress:(NSString *)address {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _address = [address copy];
    return self;
}

- (BluetoothDevice *)device {
    Class cls = NSClassFromString(@"BluetoothManager");
    if (![cls respondsToSelector:@selector(sharedInstance)]) return nil;
    BluetoothManager *m = [cls sharedInstance];
    if (![m respondsToSelector:@selector(connectedDevices)]) return nil;
    for (BluetoothDevice *x in [m connectedDevices])
        if ([x respondsToSelector:@selector(address)] && [x.address isEqualToString:_address]) return x;
    return nil;
}

- (void)refresh {
    BluetoothDevice *d = [self device];
    self.title = d.name ?: @"AirPods";
    NSMutableArray *rows = [NSMutableArray array];
    [rows addObject:@[@"Status", d ? @"Connected" : @"Not Connected"]];
    _mode = 0;
    if (d) {
        BOOL found = NO;
        Class bc = NSClassFromString(@"BCBatteryDeviceController");
        if (d.name.length && [bc respondsToSelector:@selector(sharedInstance)] &&
            [bc instancesRespondToSelector:@selector(connectedDevices)]) {
            for (BCBatteryDevice *b in [[bc sharedInstance] connectedDevices]) {
                if (![b respondsToSelector:@selector(name)] || ![b respondsToSelector:@selector(percentCharge)] ||
                    ![b respondsToSelector:@selector(isCharging)] || ![b.name containsString:d.name]) continue;
                NSString *v = [NSString stringWithFormat:@"%ld%%%@", (long)b.percentCharge,
                               b.isCharging ? @" (charging)" : @""];
                [rows addObject:@[b.name, v]];
                found = YES;
            }
        }
        if (!found) {
            int level = [d respondsToSelector:@selector(batteryLevel)] ? [d batteryLevel] : -1;
            [rows addObject:@[@"Battery", (level >= 0 && level <= 100)
                ? [NSString stringWithFormat:@"%d%%", level] : @"Unavailable"]];
        }
        if ([d respondsToSelector:@selector(inEarDetectEnabled)])
            [rows addObject:@[@"Ear Detection", d.inEarDetectEnabled ? @"On" : @"Off"]];
        if ([d respondsToSelector:@selector(productId)]) [rows addObject:@[@"Reported Product ID", [NSString stringWithFormat:@"0x%04X", d.productId]]];
        if ([d respondsToSelector:@selector(listeningMode)]) _mode = d.listeningMode;
    }
    if (_mode >= 1 && _mode <= 4)
        [rows addObject:@[@"Noise Mode", @[@"Off", @"Noise Cancellation", @"Transparency", @"Adaptive"][_mode - 1]]];
    NSUserDefaults *p = [[NSUserDefaults alloc] initWithSuiteName:@"com.local.airpodssettings"];
    _canWrite = [p boolForKey:@"noiseControl"];
    _rows = rows;
    [self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    [_timer invalidate];
    __weak typeof(self) weakSelf = self;
    // Only runs while this page is on screen.
    _timer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) {
        [weakSelf refresh];
    }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_timer invalidate];
    _timer = nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return (_canWrite && _mode >= 1 && _mode <= 4) ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? _rows.count : 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? @"Noise Control (experimental)" : nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s != 1) return nil;
    return _mode == 4 ? @"Current mode: Adaptive." : @"The selection shows the mode the system reports.";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        cell.textLabel.text = _rows[ip.row][0];
        cell.detailTextLabel.text = _rows[ip.row][1];
        return cell;
    }
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"Off", @"Noise Cancel", @"Transparency"]];
    seg.selectedSegmentIndex = _mode <= 3 ? (NSInteger)_mode - 1 : UISegmentedControlNoSegment;
    [seg addTarget:self action:@selector(modeChanged:) forControlEvents:UIControlEventValueChanged];
    seg.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:seg];
    UILayoutGuide *g = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [seg.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [seg.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [seg.topAnchor constraintEqualToAnchor:g.topAnchor],
        [seg.bottomAnchor constraintEqualToAnchor:g.bottomAnchor]]];
    return cell;
}

- (void)modeChanged:(UISegmentedControl *)seg {
    BluetoothDevice *d = [self device];
    if ([d respondsToSelector:@selector(setListeningMode:)])
        [d setListeningMode:(unsigned)seg.selectedSegmentIndex + 1];
    // Re-read so the control never claims a change that did not happen.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self refresh]; });
}
@end
