#import <UIKit/UIKit.h>

@interface BluetoothDevice : NSObject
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

@interface APSDetailController : UITableViewController
- (instancetype)initWithAddress:(NSString *)address;
@end

BluetoothDevice *APSCurrentDevice(void);

extern BOOL APSHooked;
void APSDiagStart(void);
