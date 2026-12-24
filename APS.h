#import <UIKit/UIKit.h>

typedef struct { unsigned char b[5]; } APSBattery;
@interface BluetoothDevice : NSObject
- (BOOL)batteryStatus:(APSBattery *)status;
- (void)setUserName:(NSString *)name;
- (NSString *)name;
- (NSString *)address;
- (BOOL)connected;
- (BOOL)isAppleAudioDevice;
- (unsigned)productId;
- (int)batteryLevel;
- (unsigned)listeningMode;
- (BOOL)setListeningMode:(unsigned)mode;
- (BOOL)inEarDetectEnabled;
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)connectedDevices;
@end

@interface BCBatteryDevice : NSObject
- (NSString *)name;
- (NSInteger)percentCharge;
- (BOOL)isCharging;
@end

@interface BCBatteryDeviceController : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)connectedDevices;
@end

// Base class of real Settings pages (Preferences.framework).
@interface PSViewController : UIViewController
- (id)specifier;
- (void)setSpecifier:(id)specifier;
@end
@protocol APSProperties
- (id)propertyForKey:(NSString *)key;
@end

@interface APSDetailController : PSViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, readonly) UITableView *tableView;
- (instancetype)initWithAddress:(NSString *)address;
@end

@interface APSModernController : PSViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, readonly) UITableView *tableView;
@end

BluetoothDevice *APSCurrentDevice(void);

extern BOOL APSHooked;
void APSDiagStart(void);
