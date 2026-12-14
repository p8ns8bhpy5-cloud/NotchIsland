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
        ANILogAlways(@"module event id=%@ darwin=%@", [obj ani_moduleIdentifier], n);
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(obj, @selector(ani_handleDarwin:), n);
        } @catch (NSException *e) {
            ANILogAlways(@"module %@ handleDarwin exception: %@ reason=%@",
                         [obj ani_moduleIdentifier], NSStringFromClass([e class]), e.reason);
        }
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
    // 注意：此处不再二次判断 ani_isEnabled。调用方（Controller 首次启动、
    // ani_configurationDidChange 热切换）都已按当前配置判断；而 Config 用独立串行队列
    // 异步 reload，存在“调用方读到新值、本方法再读时快照尚未刷新”的时序窗口，
    // 二次检查会误判 NO，导致“开关已打开但模块永不启动”。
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
            // 轮询回调必须兜底：子类 ani_poll 访问系统服务（如 UIPasteboard）若抛异常，
            // 未捕获会直接在 SpringBoard 主线程崩溃/重启。
            @try {
                [weakSelf ani_poll];
            } @catch (NSException *e) {
                ANILogAlways(@"module %@ poll exception: %@ reason=%@",
                             weakSelf.moduleID, NSStringFromClass([e class]), e.reason);
            }
        }];
    }
    // 生命周期关键日志前置到 ani_onStart 之前：即使子类 onStart 抛异常，也能看到
    // “已启动”，不会再出现“开关 enabled=1 但没有 module start 日志”的假象。
    ANILogAlways(@"module start id=%@ enabled=%d notif=%lu darwin=%lu poll=%.2f",
                 self.moduleID, [self ani_isEnabled],
                 (unsigned long)self.notificationNames.count,
                 (unsigned long)self.darwinNames.count, self.pollInterval);
    @try {
        [self ani_onStart];
    } @catch (NSException *e) {
        ANILogAlways(@"module %@ onStart exception: %@ reason=%@",
                     self.moduleID, NSStringFromClass([e class]), e.reason);
    }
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
    ANILogAlways(@"module stop id=%@", self.moduleID);
}

- (void)ani_configurationDidChange {
    BOOL enabled = [self ani_isEnabled];
    ANILog(@"module config id=%@ enabled=%d started=%d", self.moduleID, enabled, self.started);
    if (enabled && !self.started) [self ani_start];
    else if (!enabled && self.started) [self ani_stop];
    else if (enabled && self.started) [self ani_onStart];
}

- (void)ani_notificationBridge:(NSNotification *)note {
    // 统一事件入口日志：确认系统通知是否真的到达 SpringBoard 进程。
    // 用 Always 落盘：用户无需手动开 debug 开关，回传日志即可判断“事件没到”还是“到了没弹卡”。
    ANILogAlways(@"module event id=%@ notif=%@", self.moduleID, note.name);
    @try {
        [self ani_handleNotification:note];
    } @catch (NSException *e) {
        ANILogAlways(@"module %@ handleNotification exception: %@ reason=%@",
                     self.moduleID, NSStringFromClass([e class]), e.reason);
    }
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

#pragma mark - 剪贴板提示（私有通知 + changeCount 轮询双保险）

@interface AxsNotchIslandClipboardModule : AxsNotchIslandEventModule
@property (nonatomic, assign) NSInteger lastChangeCount;
@property (nonatomic, copy) NSString *lastContent;
@property (nonatomic, assign) BOOL pasteboardAvailable;
@property (nonatomic, assign) NSInteger consecutiveFailures;
@end
@implementation AxsNotchIslandClipboardModule

- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"clipboard"; self.moduleTitle = @"剪贴板提示"; self.enabledKey = ANIKeyExpClipboard;
        self.cardKind = ANICardKindClipboard;
        // 私有 UIKit 通知：在粘贴板变化的进程内 post；SpringBoard 不一定收到，故再用轮询兜底。
        self.notificationNames = @[@"_UIPasteboardChangedNotification"];
        // 2s 轮询：降低对 SpringBoard 主线程的访问频率，避免高频访问 UIPasteboard 造成卡顿。
        self.pollInterval = 2.0;
        self.pasteboardAvailable = YES;
    }
    return self;
}

// 统一的安全读取入口：任何异常都返回 nil，绝不向上抛（防止 timer/通知回调在 SpringBoard 崩溃）。
- (UIPasteboard *)ani_safePasteboard {
    @try {
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        if (!pb) {
            ANILogAlways(@"clipboard generalPasteboard returned nil");
            return nil;
        }
        return pb;
    } @catch (NSException *e) {
        ANILogAlways(@"clipboard generalPasteboard exception: %@ reason=%@",
                     NSStringFromClass([e class]), e.reason);
        return nil;
    }
}

- (void)ani_onStart {
    // 以当前剪贴板为基线，避免启动瞬间把历史内容当成“新复制”弹卡。
    UIPasteboard *pb = [self ani_safePasteboard];
    if (!pb) {
        self.pasteboardAvailable = NO;
        ANILogAlways(@"clipboard module unavailable in this process, polling disabled");
        return;
    }
    @try {
        self.lastChangeCount = pb.changeCount;
        self.lastContent = pb.string ?: @"";
        self.pasteboardAvailable = YES;
        self.consecutiveFailures = 0;
        ANILogAlways(@"clipboard module baseline changeCount=%ld", (long)self.lastChangeCount);
    } @catch (NSException *e) {
        self.pasteboardAvailable = NO;
        ANILogAlways(@"clipboard baseline exception: %@ reason=%@",
                     NSStringFromClass([e class]), e.reason);
    }
}

- (void)ani_handleNotification:(NSNotification *)note {
    [self checkPasteboard];
}

- (void)ani_poll {
    [self checkPasteboard];
}

- (void)checkPasteboard {
    if (!self.pasteboardAvailable) return;
    // UIPasteboard 读取放主线程，避免跨线程访问。
    axs_notchisland_on_main(^{
        @try {
            UIPasteboard *pb = [self ani_safePasteboard];
            if (!pb) {
                [self ani_noteFailure];
                return;
            }
            NSInteger count = pb.changeCount;
            self.consecutiveFailures = 0;
            if (count == self.lastChangeCount) return;
            self.lastChangeCount = count;

            NSString *text = pb.string;
            if (text.length == 0) {
                // 图片 / 其他类型：changeCount 变化但无文本。
                if (self.lastContent.length == 0) return; // 连续非文本不重复提示
                self.lastContent = @"";
                [self presentTransientTitle:@"已复制" subtitle:@"图片或其他内容" duration:2.0];
                ANILogAlways(@"clipboard changed (non-text) count=%ld", (long)count);
                return;
            }
            // 相同内容重复复制不打扰。
            if ([text isEqualToString:self.lastContent]) return;
            self.lastContent = text;

            NSString *preview = [text stringByReplacingOccurrencesOfString:@"[\r\n]+"
                                                               withString:@" "
                                                                  options:NSRegularExpressionSearch
                                                                    range:NSMakeRange(0, text.length)];
            preview = [preview stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (preview.length > 48) preview = [[preview substringToIndex:48] stringByAppendingString:@"…"];
            [self presentTransientTitle:@"已复制" subtitle:preview.length ? preview : @"（空内容）" duration:2.2];
            // 只记录长度，不记录全文，保护剪贴板隐私。
            ANILogAlways(@"clipboard changed textLen=%lu count=%ld", (unsigned long)text.length, (long)count);
        } @catch (NSException *e) {
            [self ani_noteFailure];
            ANILogAlways(@"clipboard check exception: %@ reason=%@",
                         NSStringFromClass([e class]), e.reason);
        }
    });
}

// 连续 3 次访问失败则判定本进程不可用，停止后续轮询，避免异常反复冲击主线程。
- (void)ani_noteFailure {
    self.consecutiveFailures++;
    if (self.consecutiveFailures >= 3 && self.pasteboardAvailable) {
        self.pasteboardAvailable = NO;
        ANILogAlways(@"clipboard disabled after %ld consecutive failures", (long)self.consecutiveFailures);
    }
}

@end

#pragma mark - 通知镜像（只观察系统横幅入口，不拦截、不隐藏系统横幅）

// 全局只安装一次的 hook 原 IMP。
static IMP g_ani_origBannerPost = NULL;
static void (*g_ani_origBannerPostFn)(id, SEL, id) = NULL;
static BOOL g_ani_bannerHookInstalled = NO;
// 通知去重：dedupKey -> 最近一次镜像时间。
static NSMutableDictionary<NSString *, NSDate *> *g_ani_recentNotif = nil;

// 前向声明：hook IMP 与原方法签名严格一致 void(id,SEL,id)。
static void ani_bannerPostHook(id self, SEL _cmd, id request);

static NSString *ani_notifString(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try {
        id v = [obj valueForKey:key];
        if ([v isKindOfClass:[NSString class]]) return v;
    } @catch (__unused NSException *e) {}
    return nil;
}

// 在同一对象上按候选 key 依次取第一个非空字符串。
static NSString *ani_notifFirstString(id obj, NSArray<NSString *> *keys) {
    if (!obj) return nil;
    for (NSString *k in keys) {
        NSString *v = ani_notifString(obj, k);
        if (v.length) return v;
    }
    return nil;
}

static id ani_notifValue(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try { return [obj valueForKey:key]; } @catch (__unused NSException *e) { return nil; }
}

static id ani_notifContent(id request) {
    if (!request) return nil;
    // iOS17 NCNotificationRequest.content（NCNotificationContent/UNNotificationContent）。
    id content = ani_notifValue(request, @"content");
    if (content) return content;
    // 兜底：request.notification.content（UNNotification）。
    id notification = ani_notifValue(request, @"notification");
    if (notification) {
        content = ani_notifValue(notification, @"content");
        if (content) return content;
    }
    return nil;
}

static NSString *ani_notifBundleID(id request, id content) {
    NSString *bid = nil;
    // 样本（DynamicSeth）实测 request.sectionIdentifier 即来源 bundleID，优先。
    bid = ani_notifString(request, @"sectionIdentifier");
    if (bid.length) return bid;
    bid = ani_notifString(request, @"bundleIdentifier");
    if (bid.length) return bid;
    bid = ani_notifString(content, @"bundleIdentifier");
    if (bid.length) return bid;
    @try {
        id section = [request valueForKey:@"section"];
        bid = ani_notifString(section, @"identifier") ?: ani_notifString(section, @"bundleIdentifier");
    } @catch (__unused NSException *e) {}
    if (bid.length) return bid;
    @try {
        id source = [request valueForKey:@"source"];
        bid = ani_notifString(source, @"bundleIdentifier");
    } @catch (__unused NSException *e) {}
    return bid;
}

static NSString *ani_truncateOneLine(NSString *s, NSUInteger max) {
    if (s.length == 0) return nil;
    NSString *one = [s stringByReplacingOccurrencesOfString:@"[\r\n]+"
                                                 withString:@" "
                                                    options:NSRegularExpressionSearch
                                                      range:NSMakeRange(0, s.length)];
    one = [one stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (one.length > max) one = [[one substringToIndex:max] stringByAppendingString:@"…"];
    return one;
}

@interface AxsNotchIslandNotificationModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandNotificationModule

- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"notification"; self.moduleTitle = @"通知进刘海";
        self.cardKind = ANICardKindAlert;
        // 无系统通知/轮询，完全由 banner hook 驱动。
    }
    return self;
}

// 两个实验开关任一开启即启用镜像（“通知弹窗进刘海”与“通知进刘海”当前共用镜像）。
- (BOOL)ani_isEnabled {
    return [AxsNotchIslandKeys boolForKey:ANIKeyExpNotifNotch]
        || [AxsNotchIslandKeys boolForKey:ANIKeyExpAlertNotch];
}

- (void)ani_start {
    // v16 稳定优先：彻底不安装任何私有方法 hook（含 v13 遗留 banner hook）。
    // 通知镜像暂由系统通知兜底；待真机崩溃日志定位后再按 DynamicSeth 反汇编逐个恢复。
    ANILogAlways(@"notification module: runtime hook 已在 v16 关闭（零 hook 稳定版）");
    [super ani_start];
}

- (void)installBannerHook {
    // v16：无条件短路，确保 method_setImplementation 运行时绝不被调用。
    ANILogAlways(@"notification hook install skipped (v16 zero-hook build)");
    return;
    if (g_ani_bannerHookInstalled) return;
    @synchronized ([AxsNotchIslandNotificationModule class]) {
        if (g_ani_bannerHookInstalled) return;
        @try {
            Class cls = NSClassFromString(@"SBNotificationBannerDestination");
            SEL sel = NSSelectorFromString(@"postNotificationRequest:");
            if (!cls || !sel) {
                ANILogAlways(@"notification hook: SBNotificationBannerDestination/postNotificationRequest: 不存在，镜像不可用");
                return;
            }
            Method m = class_getInstanceMethod(cls, sel);
            if (!m) {
                ANILogAlways(@"notification hook: 未找到实例方法 postNotificationRequest:");
                return;
            }
            g_ani_origBannerPost = method_getImplementation(m);
            g_ani_origBannerPostFn = (void (*)(id, SEL, id))g_ani_origBannerPost;
            method_setImplementation(m, (IMP)ani_bannerPostHook);
            g_ani_bannerHookInstalled = YES;
            ANILogAlways(@"notification hook: 已安装 SBNotificationBannerDestination postNotificationRequest:");
        } @catch (NSException *e) {
            ANILogAlways(@"notification hook install exception: %@ reason=%@",
                         NSStringFromClass([e class]), e.reason);
        }
    }
}

// hook 回调（C 函数）：先做只读快照并投递镜像卡，再放行原实现，
// 保证系统横幅与通知中心完全不受影响（先快照可避免原方法改动 request）。
static void ani_bannerPostHook(id self, SEL _cmd, id request) {
    @try {
        [AxsNotchIslandNotificationModule handleIncomingRequest:request];
    } @catch (NSException *e) {
        ANILog(@"notification mirror exception: %@", e);
    }
    if (g_ani_origBannerPostFn) {
        g_ani_origBannerPostFn(self, _cmd, request);
    }
}

+ (void)handleIncomingRequest:(id)request {
    // hook 全局常驻，回调内再次门控总开关与子开关，关闭后绝不弹卡。
    if (![AxsNotchIslandKeys boolForKey:ANIKeyEnabled]) return;
    BOOL on = [AxsNotchIslandKeys boolForKey:ANIKeyExpNotifNotch]
           || [AxsNotchIslandKeys boolForKey:ANIKeyExpAlertNotch];
    if (!on || !request) return;

    id notification = ani_notifValue(request, @"notification");
    id content = ani_notifContent(request);

    // 标题/正文/副标题：content -> notification -> request 多路径兜底。
    NSString *title = ani_notifFirstString(content, @[@"title"]);
    if (!title) title = ani_notifFirstString(notification, @[@"title"]);
    if (!title) title = ani_notifFirstString(request, @[@"title", @"text"]);

    NSString *body = ani_notifFirstString(content, @[@"body"]);
    if (!body) body = ani_notifFirstString(notification, @[@"body"]);
    if (!body) body = ani_notifFirstString(request, @[@"body", @"text"]);

    NSString *subtitle = ani_notifFirstString(content, @[@"subtitle"]);
    if (!subtitle) subtitle = ani_notifFirstString(notification, @[@"subtitle"]);

    NSString *bundleID = ani_notifBundleID(request, content);
    // 去重标识：样本实测 notificationIdentifier 最可靠，其次 identifier/threadIdentifier。
    NSString *ident = ani_notifString(request, @"notificationIdentifier");
    if (ident.length == 0) ident = ani_notifString(request, @"identifier");
    if (ident.length == 0) ident = ani_notifString(content, @"threadIdentifier");

    NSString *displayTitle = title.length ? title : (subtitle.length ? subtitle : @"新通知");
    NSString *displayBody = body.length ? body : subtitle;
    NSString *dedup = ident.length ? ident
                                    : [NSString stringWithFormat:@"%@|%@", displayTitle, displayBody ?: @""];

    // 3 秒内同一通知（含系统重复投递/更新）只镜像一次。
    NSDate *now = [NSDate date];
    @synchronized ([AxsNotchIslandNotificationModule class]) {
        if (!g_ani_recentNotif) g_ani_recentNotif = [NSMutableDictionary dictionary];
        NSDate *last = g_ani_recentNotif[dedup];
        if (last && [now timeIntervalSinceDate:last] < 3.0) return;
        g_ani_recentNotif[dedup] = now;
        if (g_ani_recentNotif.count > 40) {
            // 简单清理：删掉最早的若干条。
            NSArray *sorted = [g_ani_recentNotif.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *k1, NSString *k2) {
                return [g_ani_recentNotif[k1] compare:g_ani_recentNotif[k2]];
            }];
            for (NSString *oldKey in [sorted subarrayWithRange:NSMakeRange(0, sorted.count - 30)]) {
                [g_ani_recentNotif removeObjectForKey:oldKey];
            }
        }
    }

    NSString *detail = nil;
    if (bundleID.length) {
        detail = [AxsNotchIslandModuleBase ani_appNameForBundleID:bundleID];
        if (detail.length == 0) detail = bundleID;
    }

    ANILogAlways(@"notification mirror title=%@ bodyLen=%lu bundle=%@",
                 displayTitle, (unsigned long)displayBody.length, bundleID ?: @"-");

    NSString *sub = ani_truncateOneLine(displayBody, 60);
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindAlert
                                                              moduleID:@"notification"
                                                           identifier:@"banner"];
            card.title = displayTitle;
            card.subtitle = sub;
            card.detail = detail;
            card.persistent = NO;
            card.transientDuration = 3.5;
            card.priority = 90;
            card.actionBundleID = bundleID;
            [[AxsNotchIslandBus sharedBus] ani_presentTransientCard:card duration:3.5];
        } @catch (NSException *e) {
            ANILogAlways(@"notification mirror present exception: %@ reason=%@",
                         NSStringFromClass([e class]), e.reason);
        }
    });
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
        [[AxsNotchIslandClipboardModule alloc] init],
        [[AxsNotchIslandNotificationModule alloc] init],
    ];
}

@end
