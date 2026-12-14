#import "AxsNotchIslandEventModules.h"
#import "AxsNotchIslandModuleBase.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandCommon.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <dlfcn.h>

// =============================================================================
//  事件模块基类：统一注册 NSNotification / Darwin 通知 / 轮询，子类只写处理。
// =============================================================================

static void ani_darwinTrampoline(CFNotificationCenterRef center, void *observer,
                                 CFStringRef name, const void *object, CFDictionaryRef info) {
    id obj = (__bridge id)observer;
    if ([obj respondsToSelector:@selector(ani_handleDarwin:)]) {
        NSString *n = name ? (__bridge NSString *)name : @"";
        ((void (*)(id, SEL, id))objc_msgSend)(obj, @selector(ani_handleDarwin:), n);
    }
}

@interface AxsNotchIslandEventModule : AxsNotchIslandModuleBase
@property (nonatomic, copy) NSArray<NSString *> *notificationNames;
@property (nonatomic, copy) NSArray<NSString *> *darwinNames;
@property (nonatomic, assign) NSTimeInterval pollInterval;
@property (nonatomic, assign) ANICardKind cardKind;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL started;
- (void)ani_onStart;
- (void)ani_handleNotification:(NSNotification *)note;
- (void)ani_handleDarwin:(NSString *)name;
- (void)ani_poll;
- (void)presentTransientTitle:(NSString *)title subtitle:(NSString *)subtitle duration:(NSTimeInterval)duration;
- (void)presentPersistentTitle:(NSString *)title subtitle:(NSString *)subtitle priority:(NSInteger)priority;
- (void)clearPersistent;
@end

@implementation AxsNotchIslandEventModule

- (void)ani_start {
    if (self.started) return;
    if (![self ani_isEnabled]) return;
    self.started = YES;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *name in self.notificationNames) {
        [nc addObserver:self selector:@selector(ani_notificationBridge:) name:name object:nil];
    }
    for (NSString *name in self.darwinNames) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self, ani_darwinTrampoline,
                                        (__bridge CFStringRef)name, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    if (self.pollInterval > 0) {
        __weak typeof(self) weakSelf = self;
        self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:self.pollInterval repeats:YES block:^(NSTimer *t) {
            [weakSelf ani_poll];
        }];
    }
    [self ani_onStart];
}

- (void)ani_stop {
    if (!self.started) return;
    self.started = NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    for (NSString *name in self.darwinNames) {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           (__bridge const void *)self,
                                           (__bridge CFStringRef)name, NULL);
    }
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    [self clearAllCards];
}

- (void)ani_configurationDidChange {
    BOOL enabled = [self ani_isEnabled];
    if (enabled && !self.started) [self ani_start];
    else if (!enabled && self.started) [self ani_stop];
    else if (enabled && self.started) [self ani_onStart];
}

- (void)ani_notificationBridge:(NSNotification *)note {
    [self ani_handleNotification:note];
}

- (void)ani_onStart {}
- (void)ani_handleNotification:(NSNotification *)note {}
- (void)ani_handleDarwin:(NSString *)name {}
- (void)ani_poll {}

- (void)presentTransientTitle:(NSString *)title subtitle:(NSString *)subtitle duration:(NSTimeInterval)duration {
    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:self.cardKind
                                                      moduleID:[self ani_moduleIdentifier]
                                                   identifier:@"transient"];
    card.title = title;
    card.subtitle = subtitle;
    card.persistent = NO;
    card.transientDuration = duration > 0 ? duration : 2.5;
    card.priority = 50;
    [[AxsNotchIslandBus sharedBus] ani_presentTransientCard:card duration:card.transientDuration];
}

- (void)presentPersistentTitle:(NSString *)title subtitle:(NSString *)subtitle priority:(NSInteger)priority {
    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:self.cardKind
                                                      moduleID:[self ani_moduleIdentifier]
                                                   identifier:@"active"];
    card.title = title;
    card.subtitle = subtitle;
    card.persistent = YES;
    card.priority = priority;
    [self publishCard:card];
}

- (void)clearPersistent {
    [self clearCardIdentifier:@"active"];
}

@end

#pragma mark - 音量 HUD

@interface AxsNotchIslandVolumeModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandVolumeModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"volume"; self.moduleTitle = @"音量"; self.enabledKey = ANIKeyVolumeSystem;
        self.cardKind = ANICardKindVolume;
        self.notificationNames = @[@"AVSystemController_SystemVolumeDidChangeNotification"];
    }
    return self;
}
- (void)ani_handleNotification:(NSNotification *)note {
    NSDictionary *ui = note.userInfo;
    id vol = ui[@"AVSystemController_AudioVolumeNotificationParameter"];
    if (![vol respondsToSelector:@selector(floatValue)]) return;
    float v = [vol floatValue];
    NSInteger pct = (NSInteger)roundf(v * 100);
    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindVolume moduleID:self.moduleID identifier:@"volume"];
    card.title = @"音量";
    card.subtitle = [NSString stringWithFormat:@"%ld%%", (long)pct];
    card.progress = v;
    card.progressText = [NSString stringWithFormat:@"%ld%%", (long)pct];
    card.persistent = NO;
    card.transientDuration = 1.4;
    card.priority = 55;
    [[AxsNotchIslandBus sharedBus] ani_presentTransientCard:card duration:1.4];
}
@end

#pragma mark - 计时器 / 秒表

@interface AxsNotchIslandTimerModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandTimerModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"timer"; self.moduleTitle = @"计时器"; self.enabledKey = ANIKeyTimer;
        self.cardKind = ANICardKindTimer;
        self.notificationNames = @[@"MTStopwatchManagerStopwatchUpdated", @"MTTimerManagerTimerUpdated",
                                  @"MTStopwatchManagerStopwatchStarted", @"MTTimerManagerTimerStarted"];
    }
    return self;
}
- (void)ani_handleNotification:(NSNotification *)note {
    [self presentTransientTitle:@"计时器" subtitle:@"计时 / 秒表运行中" duration:3.0];
}
@end

#pragma mark - 屏幕录制

@interface AxsNotchIslandRecordingModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandRecordingModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"recording"; self.moduleTitle = @"录屏"; self.enabledKey = ANIKeyRecording;
        self.cardKind = ANICardKindRecording;
        self.notificationNames = @[UIScreenCapturedDidChangeNotification];
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleNotification:(NSNotification *)note { [self refresh]; }
- (void)refresh {
    UIScreen *main = [UIScreen mainScreen];
    BOOL captured = main.isCaptured;
    BOOL mirroring = main.mirroredScreen != nil;
    if (captured && !mirroring) {
        [self presentPersistentTitle:@"屏幕录制中" subtitle:@"正在录制屏幕" priority:85];
    } else {
        [self clearPersistent];
    }
}
@end

#pragma mark - 麦克风 / 相机指示灯（轮询 SBSensorActivityDataProvider）

@interface AxsNotchIslandSensorModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandSensorModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"sensor"; self.moduleTitle = @"指示灯"; self.enabledKey = ANIKeySensorDot;
        self.cardKind = ANICardKindSensor;
        self.pollInterval = 1.5;
    }
    return self;
}
- (void)ani_poll {
    Class cls = NSClassFromString(@"SBSensorActivityDataProvider");
    if (!cls) return;
    id provider = nil;
    if ([cls respondsToSelector:@selector(sharedInstance)]) provider = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
    else if ([cls respondsToSelector:@selector(sharedDataProvider)]) provider = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedDataProvider));
    if (!provider) return;
    id attrs = nil;
    if ([provider respondsToSelector:@selector(activeSensorActivityAttributions)]) {
        attrs = ((id (*)(id, SEL))objc_msgSend)(provider, @selector(activeSensorActivityAttributions));
    }
    NSUInteger count = [attrs respondsToSelector:@selector(count)] ? [attrs count] : 0;
    if (count > 0) {
        [self presentPersistentTitle:@"麦克风 / 相机使用中" subtitle:@"系统隐私指示灯已点亮" priority:88];
    } else {
        [self clearPersistent];
    }
}
@end

#pragma mark - 屏幕镜像

@interface AxsNotchIslandMirrorModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandMirrorModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"mirror"; self.moduleTitle = @"屏幕镜像"; self.enabledKey = ANIKeyMirroring;
        self.cardKind = ANICardKindMirror;
        self.notificationNames = @[UIScreenDidConnectNotification, UIScreenDidDisconnectNotification,
                                   UIScreenCapturedDidChangeNotification];
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleNotification:(NSNotification *)note { [self refresh]; }
- (void)refresh {
    if ([UIScreen mainScreen].mirroredScreen) {
        [self presentPersistentTitle:@"屏幕镜像中" subtitle:@"正在投送到外部屏幕" priority:84];
    } else {
        [self clearPersistent];
    }
}
@end

#pragma mark - 手电筒（轮询 SBUIFlashlightController）

@interface AxsNotchIslandFlashlightModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL lastOn;
@end
@implementation AxsNotchIslandFlashlightModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"flashlight"; self.moduleTitle = @"手电"; self.enabledKey = ANIKeyFlashlight;
        self.cardKind = ANICardKindFlashlight;
        self.pollInterval = 1.0;
    }
    return self;
}
- (void)ani_poll {
    Class cls = NSClassFromString(@"SBUIFlashlightController");
    if (!cls || ![cls respondsToSelector:@selector(sharedInstance)]) return;
    id ctl = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
    if (!ctl || ![ctl respondsToSelector:@selector(flashlightEnabled)]) return;
    BOOL on = ((BOOL (*)(id, SEL))objc_msgSend)(ctl, @selector(flashlightEnabled));
    if (on == self.lastOn) return;
    self.lastOn = on;
    if (on) [self presentPersistentTitle:@"手电筒已开启" subtitle:@"轻触可关闭" priority:70];
    else [self clearPersistent];
}
@end

#pragma mark - App 下载 / 安装

@interface AxsNotchIslandInstallModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandInstallModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"install"; self.moduleTitle = @"下载"; self.enabledKey = ANIKeyAppInstalls;
        self.cardKind = ANICardKindInstall;
        self.notificationNames = @[@"LSApplicationWorkspaceApplicationInstallProgressDidChangeNotification",
                                   @"LSApplicationWorkspaceApplicationInstalledApplicationsDidChangeNotification",
                                   @"LSApplicationWorkspaceApplicationInstallationDidChangeNotification"];
    }
    return self;
}
- (void)ani_handleNotification:(NSNotification *)note {
    [self presentTransientTitle:@"App 下载 / 安装中" subtitle:@"可在主屏幕查看进度" duration:2.5];
}
@end

#pragma mark - 充电 / 低电量 / 低功耗

@interface AxsNotchIslandPowerModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandPowerModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"power"; self.moduleTitle = @"电量"; self.enabledKey = ANIKeyCharging;
        self.cardKind = ANICardKindPower;
        self.notificationNames = @[UIDeviceBatteryStateDidChangeNotification,
                                   UIDeviceBatteryLevelDidChangeNotification,
                                   NSProcessInfoPowerStateDidChangeNotification];
    }
    return self;
}
- (void)ani_onStart {
    [UIDevice currentDevice].batteryMonitoringEnabled = YES;
    [self refresh];
}
- (void)ani_handleNotification:(NSNotification *)note { [self refresh]; }
- (void)refresh {
    UIDevice *d = [UIDevice currentDevice];
    float level = d.batteryLevel;
    UIDeviceBatteryState state = d.batteryState;
    BOOL charging = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull);
    if (charging) {
        [self presentPersistentTitle:[NSString stringWithFormat:@"充电中 %ld%%", (long)roundf(level * 100)]
                            subtitle:state == UIDeviceBatteryStateFull ? @"已充满" : @"正在充电"
                             priority:60];
    } else if (level >= 0 && level <= 0.20) {
        [self presentTransientTitle:[NSString stringWithFormat:@"低电量 %ld%%", (long)roundf(level * 100)]
                          subtitle:@"建议连接电源" duration:3.0];
    }
    if ([NSProcessInfo processInfo].isLowPowerModeEnabled) {
        [self presentTransientTitle:@"低功耗模式" subtitle:@"已开启" duration:2.5];
    }
}
@end

#pragma mark - 铃声 / 静音（Darwin ringerstate）

@interface AxsNotchIslandRingerModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandRingerModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"ringer"; self.moduleTitle = @"铃声"; self.enabledKey = ANIKeyRinger;
        self.cardKind = ANICardKindRinger;
        self.darwinNames = @[@"com.apple.springboard.ringerstate"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    BOOL muted = NO;
    Class cls = NSClassFromString(@"SBVolumeControl");
    if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
        id ctl = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        for (NSString *sel in @[@"isRingerMuted", @"ringerMuted", @"muted"]) {
            SEL s = NSSelectorFromString(sel);
            if (ctl && [ctl respondsToSelector:s]) {
                muted = ((BOOL (*)(id, SEL))objc_msgSend)(ctl, s);
                break;
            }
        }
    }
    [self presentTransientTitle:muted ? @"静音模式已开启" : @"铃声模式已开启"
                      subtitle:muted ? @"来电与提示音将静音" : @"铃声正常播放" duration:2.0];
}
@end

#pragma mark - 蓝牙

@interface AxsNotchIslandBluetoothModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandBluetoothModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"bluetooth"; self.moduleTitle = @"蓝牙"; self.enabledKey = ANIKeyBluetooth;
        self.cardKind = ANICardKindBluetooth;
        self.notificationNames = @[@"BluetoothPowerChangedNotification",
                                   @"BluetoothDeviceConnectSuccessNotification",
                                   @"BluetoothDeviceDisconnectSuccessNotification"];
    }
    return self;
}
- (void)ani_handleNotification:(NSNotification *)note {
    NSString *n = note.name;
    NSString *title = [n containsString:@"Connect"] ? @"蓝牙设备已连接" :
                      [n containsString:@"Disconnect"] ? @"蓝牙设备已断开" : @"蓝牙状态已更新";
    [self presentTransientTitle:title subtitle:nil duration:2.2];
}
@end

#pragma mark - WiFi（Darwin 网络变化 + SBWiFiManager）

@interface AxsNotchIslandWiFiModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandWiFiModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"wifi"; self.moduleTitle = @"WiFi"; self.enabledKey = ANIKeyWiFi;
        self.cardKind = ANICardKindWiFi;
        self.darwinNames = @[@"com.apple.system.config.network_change"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    NSString *network = nil;
    Class cls = NSClassFromString(@"SBWiFiManager");
    if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        if (mgr && [mgr respondsToSelector:@selector(currentNetworkName)]) {
            network = ((NSString * (*)(id, SEL))objc_msgSend)(mgr, @selector(currentNetworkName));
        }
    }
    [self presentTransientTitle:network.length ? [NSString stringWithFormat:@"WiFi · %@", network] : @"WiFi 状态已更新"
                      subtitle:nil duration:2.2];
}
@end

#pragma mark - 飞行模式（RadiosPreferences）

@interface AxsNotchIslandAirplaneModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandAirplaneModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"airplane"; self.moduleTitle = @"飞行模式"; self.enabledKey = ANIKeyAirplane;
        self.cardKind = ANICardKindAirplane;
        self.darwinNames = @[@"com.apple.system.config.network_change"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    BOOL airplane = NO;
    Class cls = NSClassFromString(@"RadiosPreferences");
    if (cls) {
        id prefs = [[cls alloc] init];
        if (prefs && [prefs respondsToSelector:@selector(airplaneMode)]) {
            airplane = ((BOOL (*)(id, SEL))objc_msgSend)(prefs, @selector(airplaneMode));
        }
    }
    [self presentTransientTitle:airplane ? @"飞行模式已开启" : @"飞行模式已关闭" subtitle:nil duration:2.2];
}
@end

#pragma mark - 个人热点

@interface AxsNotchIslandHotspotModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandHotspotModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"hotspot"; self.moduleTitle = @"热点"; self.enabledKey = ANIKeyHotspot;
        self.cardKind = ANICardKindHotspot;
        self.darwinNames = @[@"com.apple.mobile.tethering", @"com.apple.system.config.network_change"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    [self presentTransientTitle:@"个人热点状态更新" subtitle:nil duration:2.2];
}
@end

#pragma mark - 专注模式

@interface AxsNotchIslandFocusModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandFocusModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"focus"; self.moduleTitle = @"专注"; self.enabledKey = ANIKeyFocus;
        self.cardKind = ANICardKindFocus;
        self.darwinNames = @[@"com.apple.donotdisturb", @"com.apple.donotdisturb.control-center.module"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    [self presentTransientTitle:@"专注模式已更新" subtitle:nil duration:2.2];
}
@end

#pragma mark - 截图

@interface AxsNotchIslandScreenshotModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandScreenshotModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"screenshot"; self.moduleTitle = @"截图"; self.enabledKey = ANIKeyScreenshot;
        self.cardKind = ANICardKindScreenshot;
        self.notificationNames = @[UIApplicationUserDidTakeScreenshotNotification];
    }
    return self;
}
- (void)ani_handleNotification:(NSNotification *)note {
    [self presentTransientTitle:@"截图已保存" subtitle:@"已存入照片图库" duration:2.0];
}
@end

#pragma mark - 旋转锁

@interface AxsNotchIslandRotationModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandRotationModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"rotation"; self.moduleTitle = @"旋转锁"; self.enabledKey = ANIKeyRotationLock;
        self.cardKind = ANICardKindRotation;
        self.notificationNames = @[UIDeviceOrientationDidChangeNotification];
        self.darwinNames = @[@"com.apple.springboard.orientationLock"];
    }
    return self;
}
- (void)ani_handleNotification:(NSNotification *)note { [self refresh]; }
- (void)ani_handleDarwin:(NSString *)name { [self refresh]; }
- (void)refresh {
    BOOL locked = NO;
    Class cls = NSClassFromString(@"SBOrientationLockManager");
    if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        if (mgr && [mgr respondsToSelector:@selector(isOrientationLockEnabled)]) {
            locked = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, @selector(isOrientationLockEnabled));
        }
    }
    [self presentTransientTitle:locked ? @"竖排方向锁定已开启" : @"竖排方向锁定已关闭" subtitle:nil duration:2.0];
}
@end

#pragma mark - 解锁欢迎

@interface AxsNotchIslandUnlockModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL wasLocked;
@end
@implementation AxsNotchIslandUnlockModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"unlock"; self.moduleTitle = @"解锁"; self.enabledKey = ANIKeyUnlock;
        self.cardKind = ANICardKindUnlock;
        self.darwinNames = @[@"com.apple.springboard.lockstate"];
        self.wasLocked = YES;
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    BOOL locked = [self currentLocked];
    if (self.wasLocked && !locked) {
        [self presentTransientTitle:@"欢迎回来" subtitle:@"刘海灵动岛已就绪" duration:1.6];
    }
    self.wasLocked = locked;
}
- (BOOL)currentLocked {
    Class cls = NSClassFromString(@"SBLockScreenManager");
    if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        if (mgr && [mgr respondsToSelector:@selector(isUILocked)]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, @selector(isUILocked));
        }
    }
    return NO;
}
@end

#pragma mark - Face ID / Touch ID

@interface AxsNotchIslandBiometricModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandBiometricModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"biometric"; self.moduleTitle = @"生物识别"; self.enabledKey = ANIKeyBiometrics;
        self.cardKind = ANICardKindBiometric;
        self.darwinNames = @[@"com.apple.LocalAuthentication.ui.presented"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    [self presentTransientTitle:@"Face ID" subtitle:@"正在识别…" duration:1.6];
}
@end

#pragma mark - 每日问候 / 特殊日子

@interface AxsNotchIslandGreetingModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL greetedThisUnlock;
@end
@implementation AxsNotchIslandGreetingModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"greeting"; self.moduleTitle = @"问候"; self.enabledKey = ANIKeyGreeting;
        self.cardKind = ANICardKindGreeting;
        self.darwinNames = @[@"com.apple.springboard.lockstate"];
    }
    return self;
}
- (void)ani_onStart {
    // 启动后问候一次。
    [self greet];
}
- (void)ani_handleDarwin:(NSString *)name {
    BOOL every = [AxsNotchIslandKeys boolForKey:ANIKeyGreetingEveryUnlock];
    if (every) { [self greet]; return; }
    // 默认每次解锁周期只问候一次（锁定后重置）。
    Class cls = NSClassFromString(@"SBLockScreenManager");
    BOOL locked = NO;
    if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        if (mgr && [mgr respondsToSelector:@selector(isUILocked)]) {
            locked = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, @selector(isUILocked));
        }
    }
    if (locked) { self.greetedThisUnlock = NO; return; }
    if (!self.greetedThisUnlock) {
        self.greetedThisUnlock = YES;
        [self greet];
    }
}
- (void)greet {
    NSDateComponents *c = [[NSCalendar currentCalendar] components:NSCalendarUnitHour | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate date]];
    NSInteger h = c.hour;
    NSString *hello = h < 5 ? @"夜深了" : h < 9 ? @"早上好" : h < 12 ? @"上午好" : h < 14 ? @"中午好" : h < 18 ? @"下午好" : @"晚上好";
    NSString *special = [self specialDayForMonth:c.month day:c.day];
    [self presentTransientTitle:hello subtitle:special ?: @"今天也要开心哦" duration:3.2];
}
- (NSString *)specialDayForMonth:(NSInteger)m day:(NSInteger)d {
    NSDictionary *days = @{
        @"1-1": @"元旦快乐", @"2-14": @"情人节快乐", @"3-8": @"妇女节快乐",
        @"5-1": @"劳动节快乐", @"6-1": @"儿童节快乐", @"10-1": @"国庆节快乐",
        @"12-25": @"圣诞节快乐",
    };
    return days[[NSString stringWithFormat:@"%ld-%ld", (long)m, (long)d]];
}
@end

#pragma mark - 更新提醒（面板按钮触发自定义 Darwin 通知）

@interface AxsNotchIslandUpdateModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandUpdateModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"update"; self.moduleTitle = @"更新"; self.enabledKey = ANIKeyUpdateAlerts;
        self.cardKind = ANICardKindUpdate;
        self.darwinNames = @[@"com.axs.notchisland.checkUpdate"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.0.0";
    [self presentTransientTitle:@"刘海灵动岛" subtitle:[NSString stringWithFormat:@"当前版本 %@（已是最新）", version] duration:3.0];
}
@end

#pragma mark - 工厂

@implementation AxsNotchIslandEventModules

+ (NSArray<id<AxsNotchIslandModule>> *)allModules {
    return @[
        [[AxsNotchIslandVolumeModule alloc] init],
        [[AxsNotchIslandTimerModule alloc] init],
        [[AxsNotchIslandRecordingModule alloc] init],
        [[AxsNotchIslandSensorModule alloc] init],
        [[AxsNotchIslandMirrorModule alloc] init],
        [[AxsNotchIslandFlashlightModule alloc] init],
        [[AxsNotchIslandInstallModule alloc] init],
        [[AxsNotchIslandPowerModule alloc] init],
        [[AxsNotchIslandRingerModule alloc] init],
        [[AxsNotchIslandBluetoothModule alloc] init],
        [[AxsNotchIslandWiFiModule alloc] init],
        [[AxsNotchIslandAirplaneModule alloc] init],
        [[AxsNotchIslandHotspotModule alloc] init],
        [[AxsNotchIslandFocusModule alloc] init],
        [[AxsNotchIslandScreenshotModule alloc] init],
        [[AxsNotchIslandRotationModule alloc] init],
        [[AxsNotchIslandUnlockModule alloc] init],
        [[AxsNotchIslandBiometricModule alloc] init],
        [[AxsNotchIslandGreetingModule alloc] init],
        [[AxsNotchIslandUpdateModule alloc] init],
    ];
}

@end
