// Compiles the REAL tweak sources against fake Bluetooth and Settings classes.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#define dlopen(a,b) ((void*)0)        // never load Apple's private frameworks
#define majorVersion majorVersion*0+15 // let the iOS 15 guard pass
// The Simulator ships Apple's own BluetoothManager, so the fake needs its own name
// and the tweak's string lookups must be pointed at it.
static Class APSTestClass(NSString *n) {
    if ([n isEqualToString:@"BluetoothManager"]) n = @"APSFakeBluetoothManager";
    if ([n isEqualToString:@"BCBatteryDeviceController"]) return Nil;
    if ([n isEqualToString:@"BTSDeviceClassic"]) n = @"APSFakeClassic";
    if ([n isEqualToString:@"BTSDeviceConfigController"]) n = @"APSFakeConfig";
    return NSClassFromString(n);
}
#define NSClassFromString(n) APSTestClass(n)
#define BluetoothManager APSFakeBluetoothManager
#define PSViewController APSFakeViewController
#include "APSDetailController.m"
#include "APSDiagnostics.m"
#include "APSModernController.m"
#include "Tweak.m"                     // Logos output of Tweak.x

static NSArray *gDevices; static int gWrites, gFail;
#define CHECK(n,c) do { BOOL ok_=(c); gFail+=!ok_; printf("%s %s\n", ok_?"PASS":"FAIL", n); } while(0)

@implementation BluetoothDevice { @public unsigned pid; NSString *nm; }
- (NSString *)name { return nm; }
- (NSString *)address { return @"AA:BB:CC:DD:EE:FF"; }
- (unsigned)productId { return pid; }
- (int)batteryLevel { return 80; }
- (unsigned)listeningMode { return 2; }
- (BOOL)setListeningMode:(unsigned)m { gWrites++; return YES; }
- (BOOL)inEarDetectEnabled { return YES; }
@end
@implementation BluetoothManager
+ (instancetype)sharedInstance { static id m; if (!m) m=[self new]; return m; }
- (NSArray *)connectedDevices { return gDevices; }
@end
static BluetoothDevice *Dev(unsigned pid, NSString *n) { BluetoothDevice *d=[BluetoothDevice new]; d->pid=pid; d->nm=n; return d; }

@implementation PSSpecifier { NSMutableDictionary *_p; }
@synthesize identifier=_identifier, name=_name;
+ (instancetype)preferenceSpecifierNamed:(NSString *)n target:(id)t set:(SEL)s get:(SEL)g detail:(Class)d cell:(long long)c edit:(Class)e { PSSpecifier *x=[self new]; x.name=n; [x setProperty:d forKey:@"detail"]; return x; }
- (void)setProperty:(id)v forKey:(NSString *)k { if (!_p) _p=[NSMutableDictionary new]; _p[k]=v; }
- (id)propertyForKey:(NSString *)k { return _p[k]; }
@end
@implementation PSViewController { id _spec; }
- (id)specifier { return _spec; }
- (void)setSpecifier:(id)s { _spec=s; }
@end
@interface APSFakeClassic : NSObject @end
@implementation APSFakeClassic
+ (id)deviceWithDevice:(id)d { return d; }
@end
@interface APSFakeConfig : UIViewController @end
@implementation APSFakeConfig @end
static PSSpecifier *Spec(NSString *i) { PSSpecifier *s=[PSSpecifier new]; s.identifier=i; return s; }

@implementation PSUIPrefsListController { @public NSMutableArray *specs; UIViewController *shown; }
- (NSArray *)specifiers { return specs; }
- (PSSpecifier *)specifierForID:(NSString *)i { for (PSSpecifier *s in specs) if ([s.identifier isEqualToString:i]) return s; return nil; }
- (long long)indexOfSpecifier:(PSSpecifier *)s { return [specs indexOfObject:s]; }
- (PSSpecifier *)specifierAtIndexPath:(NSIndexPath *)ip { return specs[ip.row]; }
- (void)insertSpecifier:(PSSpecifier *)s atIndex:(long long)i animated:(BOOL)a { [specs insertObject:s atIndex:i]; }
- (void)removeSpecifier:(PSSpecifier *)s animated:(BOOL)a { [specs removeObject:s]; }
- (void)reloadSpecifier:(PSSpecifier *)s animated:(BOOL)a {}
- (void)removeContiguousSpecifiers:(NSArray *)s animated:(BOOL)a { [specs removeObjectsInArray:s]; }
- (void)reloadSpecifiers {}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {}
- (void)presentViewController:(UIViewController *)v animated:(BOOL)a completion:(void (^)(void))c { shown=v; }
@end

@interface FakeWindow : NSObject @property (strong) UIViewController *rootViewController; @end
@implementation FakeWindow
- (BOOL)isKeyWindow { return YES; }
@end
@interface FakeScene : NSObject @property (strong) NSArray *windows; @end
@implementation FakeScene
- (BOOL)isKindOfClass:(Class)c { return c==UIWindowScene.class || [super isKindOfClass:c]; }
@end
@interface FakeApp : NSObject @property (strong) NSSet *connectedScenes; @end
@implementation FakeApp @end
@interface FakeBoard : NSObject @property (copy) NSString *string; @end
@implementation FakeBoard @end
static FakeApp *gApp; static FakeBoard *gBoard;
static void Stub(Class c, SEL s, id (^b)(id)) { method_setImplementation(class_getClassMethod(c,s), imp_implementationWithBlock(b)); }
static void Set(NSString *k, BOOL v) { [[[NSUserDefaults alloc] initWithSuiteName:@"com.local.airpodssettings"] setBool:v forKey:k]; }

int main(void) { @autoreleasepool {
    Set(@"enabled",YES); Set(@"noiseControl",NO); Set(@"applePage",NO); Set(@"modernPage",NO);
    CHECK("fake Bluetooth manager is the one in use", NSClassFromString(@"BluetoothManager")==[BluetoothManager class]);
    unsigned ids[]={0x2002,0x200F,0x2013,0x2019,0x201B,0x200E,0x2014,0x2024,0x2027,0x200A,0x201F};
    for (int i=0;i<11;i++) { gDevices=@[Dev(ids[i],@"Renamed")]; char n[64]; snprintf(n,64,"product 0x%04X is recognised",ids[i]); CHECK(n, APSCurrentDevice()!=nil); }
    gDevices=@[Dev(0x200B,@"Powerbeats Pro"),Dev(1,@"Car Stereo")]; CHECK("unknown devices are ignored", !APSCurrentDevice());
    gDevices=@[Dev(1,@"Fake AirPods")]; CHECK("known behaviour: any name containing AirPods matches", APSCurrentDevice()!=nil);
    CHECK("tweak hooks installed on fake Settings class", APSHooked);
    CHECK("main list answers currentSpecifier (Apple page crash)", [PSUIPrefsListController instancesRespondToSelector:NSSelectorFromString(@"currentSpecifier")]);

    PSUIPrefsListController *l=[PSUIPrefsListController new];
    l->specs=[@[Spec(@"APPLE_ACCOUNT"),Spec(@"AIRPLANE_MODE"),Spec(@"WIFI")] mutableCopy];
    gDevices=@[Dev(0x2027,@"Test AirPods Pro 3")];
    Set(@"enabled",NO); [l aps_refresh]; CHECK("switched off: no row", l->specs.count==3);
    Set(@"enabled",YES); [l aps_refresh]; [l aps_refresh];
    CHECK("one row and one gap above Airplane Mode", l->specs.count==5 && [[l->specs[1] identifier] isEqualToString:@"APS_AIRPODS"]
          && [[l->specs[2] identifier] isEqualToString:@"APS_GAP"] && [[l->specs[3] identifier] isEqualToString:@"AIRPLANE_MODE"]);
    CHECK("row shows device name and icon", [[l->specs[1] name] isEqualToString:@"Test AirPods Pro 3"] && [l->specs[1] propertyForKey:@"iconImage"]);
    CHECK("row asks Settings to open our page", [l->specs[1] propertyForKey:@"detail"]==APSDetailController.class);
    APSDetailController *page=[APSDetailController new]; [page setSpecifier:l->specs[1]]; [page refresh];
    CHECK("page reads the device from its row", [page.title isEqualToString:@"Test AirPods Pro 3"]);
    Set(@"applePage",YES); gDevices=@[]; [l aps_refresh]; gDevices=@[Dev(0x2027,@"Test AirPods Pro 3")]; [l aps_refresh];
    PSSpecifier *apple=[l specifierForID:@"APS_AIRPODS"];
    CHECK("Apple page option: row carries bt-device", [apple propertyForKey:@"detail"]==APSFakeConfig.class && apple.userInfo[@"bt-device"]==gDevices[0]);
    Set(@"applePage",NO); gDevices=@[]; [l aps_refresh]; gDevices=@[Dev(0x2027,@"Test AirPods Pro 3")]; [l aps_refresh];
    CHECK("option off: our own page again", [[l specifierForID:@"APS_AIRPODS"] propertyForKey:@"detail"]==APSDetailController.class);
    Set(@"modernPage",YES); gDevices=@[]; [l aps_refresh]; gDevices=@[Dev(0x200E,@"Test AirPods Pro 3")]; [l aps_refresh];
    PSSpecifier *m=[l specifierForID:@"APS_AIRPODS"];
    CHECK("new page option: row opens it", [m propertyForKey:@"detail"]==APSModernController.class);
    APSModernController *mp=[APSModernController new]; [mp setSpecifier:m]; [mp loadViewIfNeeded]; [mp.tableView reloadData];
    [mp refresh];
    for (int s=0;s<6;s++) [mp tableView:mp.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:s]];
    CHECK("new page: 6 sections build, 5 menu rows, no writes", [mp numberOfSectionsInTableView:mp.tableView]==6 && [mp tableView:mp.tableView numberOfRowsInSection:3]==5 && gWrites==0);
    Set(@"modernPage",NO); gDevices=@[]; [l aps_refresh]; gDevices=@[Dev(0x200E,@"Test AirPods Pro 3")]; [l aps_refresh];
    gDevices=@[]; [l aps_refresh]; CHECK("disconnect removes the row", l->specs.count==3);
    gDevices=@[Dev(0x2027,@"Test AirPods Pro 3")]; [l aps_refresh]; CHECK("reconnect restores it", l->specs.count==5);
    Set(@"enabled",NO); [l aps_refresh]; CHECK("master switch removes the row", l->specs.count==3); Set(@"enabled",YES);
    [l->specs removeObjectAtIndex:1]; [l aps_refresh]; CHECK("missing AIRPLANE_MODE: no row, no crash", l->specs.count==2);

    APSDetailController *d=[[APSDetailController alloc] initWithAddress:@"AA:BB:CC:DD:EE:FF"];
    [d refresh]; CHECK("noise control hidden and nothing written by default", [d numberOfSectionsInTableView:d.tableView]==1 && gWrites==0);
    Set(@"noiseControl",YES); [d refresh]; CHECK("opting in shows control, still no write", [d numberOfSectionsInTableView:d.tableView]==2 && gWrites==0);
    Set(@"noiseControl",NO);

    FakeWindow *w=[FakeWindow new]; w.rootViewController=l; FakeScene *s=[FakeScene new]; s.windows=@[w];
    gApp=[FakeApp new]; gApp.connectedScenes=[NSSet setWithObject:s]; gBoard=[FakeBoard new];
    Stub(UIApplication.class,@selector(sharedApplication),^id(id x){ return gApp; });
    Stub(UIPasteboard.class,@selector(generalPasteboard),^id(id x){ return gBoard; });
    l->specs=[@[Spec(@"APPLE_ACCOUNT"),Spec(@"AIRPLANE_MODE")] mutableCopy];
    APSReport(); UIAlertController *a=(id)l->shown; NSString *r=a.message;
    CHECK("report: index, product ID and match", [r containsString:@"AIRPLANE_MODE index: 1"] && [r containsString:@"product 0x2027"] && [r containsString:@"Matched as AirPods: YES"]);
    CHECK("report: no Bluetooth address", r && ![r containsString:@"AA:BB"]);
    void (^copy)(id)=[a.actions.firstObject valueForKey:@"handler"]; if (copy) copy(a.actions.firstObject);
    CHECK("report: Copy puts the same text on the clipboard", [gBoard.string isEqualToString:r]);
    l->specs=[@[Spec(@"WIFI")] mutableCopy]; APSReport(); r=[(UIAlertController *)l->shown message];
    CHECK("report: missing specifier is stated with IDs", [r containsString:@"NOT FOUND"] && [r containsString:@"WIFI"]);
    printf("%d failure(s)\n",gFail); return gFail?1:0;
}}
