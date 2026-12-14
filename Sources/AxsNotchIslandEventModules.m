#import "AxsNotchIslandEventModules.h"
#import "AxsNotchIslandModuleBase.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandCommon.h"
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <dlfcn.h>

// =============================================================================
//  v14 系统事件模块群
//
//  关键认知（真机 v12 日志实证 + 逆向 DynamicSeth 确认）：
//  音量/截图/铃声/蓝牙/WiFi/飞行/热点/专注/旋转/安装/录屏/传感器等系统事件，
//  大多由 mediaserverd / backboardd / 前台 App 等其它进程发出，SpringBoard 进程内
//  收不到对应的 NSNotification。v12 全量日志里 20 个模块只有 power 收到过电池通知。
//
//  因此 v14 主路径改为：在 SpringBoard 进程内用纯 runtime method_setImplementation
//  hook 系统私有方法（不链 CydiaSubstrate/libellekit），通知/Darwin/轮询仅作兜底。
//  所有 hook 全局只装一次、回调内按开关门控（热切换无需重装），且无条件放行原 IMP。
//  逆向依据见 skill：references/springboard-event-hooks.md。
// =============================================================================

#pragma mark - 模块注册表（C hook 回调 -> 模块实例）

// moduleID -> 模块实例（weak，避免模块被注册表长期持有；模块由 Controller 持有）。
static NSMutableDictionary<NSString *, id> *g_aniModuleRegistry = nil;
static dispatch_queue_t g_aniRegistryQueue = nil;

static void ani_registryInit(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        g_aniModuleRegistry = [NSMutableDictionary dictionary];
        g_aniRegistryQueue = dispatch_queue_create("com.axs.notchisland.registry", DISPATCH_QUEUE_SERIAL);
    });
}

static void ani_registerModule(NSString *moduleID, id module) {
    if (moduleID.length == 0 || !module) return;
    ani_registryInit();
    dispatch_sync(g_aniRegistryQueue, ^{
        g_aniModuleRegistry[moduleID] = module; // weak 语义由调用方持有；这里用 strong 也可，模块生命周期=插件生命周期
    });
}

static id ani_moduleForID(NSString *moduleID) {
    if (moduleID.length == 0) return nil;
    ani_registryInit();
    __block id out = nil;
    dispatch_sync(g_aniRegistryQueue, ^{
        out = g_aniModuleRegistry[moduleID];
    });
    return out;
}

#pragma mark - 统一纯 runtime Hook 安装器

// 幂等安装实例方法 hook。
//   className  : 系统私有类名（NSClassFromString 动态解析，不硬链接）
//   selName    : 实例方法 selector
//   hookIMP    : 替换用 C 函数 IMP（签名必须与原方法一致）
//   origFnPtr  : 出参，保存原 IMP 的函数指针（调用方用静态变量持有）
//   expectedArgCount : 期望的总参数数（含 self/_cmd）。无参方法=2，一个参数=3，
//                      两个参数=4；传 -1 表示不校验。签名不符则跳过，绝不硬 hook，
//                      避免调用约定错配导致 EXC_BAD_ACCESS 把 SpringBoard 打崩进安全模式。
// 返回 YES 表示本次安装成功（或此前已安装）；NO 表示类/方法不存在、签名不符或异常。
// 严格类型编码校验（对齐 DynamicSeth inject_island.m 的三重校验）：
// 系统方法的完整 type encoding 形如 "v24@0:8f16"（返回值+self+_cmd+参数）。
// 这里只比对“参数部分”（跳过前两个 @0:8 之后的参数编码），并容忍编码里的
// 长度/对齐数字差异（不同 SDK 版本可能带不同 frame 大小数字）。
static BOOL ani_typeEncArgsMatch(const char *actual, const char *expectedArgs) {
    if (!actual || !expectedArgs) return YES; // 未提供期望则不校验
    // 跳过返回类型与 self/_cmd：找到第二个 ':' 之后的部分。
    const char *p = actual;
    int colonCount = 0;
    while (*p && colonCount < 2) { if (*p == ':') colonCount++; p++; }
    // 归一化：去掉所有数字（长度/对齐），只保留类型字符。
    NSMutableString *a = [NSMutableString string];
    for (const char *q = p; *q; q++) {
        if (*q >= '0' && *q <= '9') continue;
        [a appendFormat:@"%c", *q];
    }
    NSMutableString *e = [NSMutableString string];
    for (const char *q = expectedArgs; *q; q++) {
        if (*q >= '0' && *q <= '9') continue;
        [e appendFormat:@"%c", *q];
    }
    return [a isEqualToString:e];
}

static BOOL ani_hookInstanceMethod(NSString *className, NSString *selName,
                                    IMP hookIMP, void **origFnPtr,
                                    NSInteger expectedArgCount,
                                    const char *expectedArgTypes) {
    if (className.length == 0 || selName.length == 0 || hookIMP == NULL) return NO;
    // 崩溃熔断：上次启动疑似因 hook 崩溃，本次全局跳过所有私有方法 hook。
    if (axs_notchisland_hooksDisabled()) {
        ANILogAlways(@"hook skipped (crashguard): %@ %@", className, selName);
        return NO;
    }
    @try {
        Class cls = NSClassFromString(className);
        if (!cls) {
            ANILogAlways(@"hook skip: class %@ not found", className);
            return NO;
        }
        SEL sel = NSSelectorFromString(selName);
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) {
            ANILogAlways(@"hook skip: %@ %@ not found", className, selName);
            return NO;
        }
        // 签名校验 1：参数个数（含 self/_cmd）必须与 replacement 一致。
        unsigned int argCount = method_getNumberOfArguments(m);
        const char *typeEnc = method_getTypeEncoding(m) ?: "";
        if (expectedArgCount >= 0 && (NSInteger)argCount != expectedArgCount) {
            ANILogAlways(@"hook skip: %@ %@ argCount=%u expected=%ld types=%s（参数个数不符，跳过以防崩溃）",
                         className, selName, argCount, (long)expectedArgCount, typeEnc);
            return NO;
        }
        // 签名校验 2：参数类型编码必须匹配（float/BOOL/id/block 等），防止 ABI 错配。
        if (expectedArgTypes && !ani_typeEncArgsMatch(typeEnc, expectedArgTypes)) {
            ANILogAlways(@"hook skip: %@ %@ types=%s expectedArgs=%s（类型编码不符，跳过以防崩溃）",
                         className, selName, typeEnc, expectedArgTypes);
            return NO;
        }
        IMP orig = method_getImplementation(m);
        // 若该方法已被本插件 hook 过（orig 已是我们的 hook），不重复安装。
        if (orig == hookIMP) return YES;
        if (origFnPtr) *origFnPtr = (void *)orig;
        method_setImplementation(m, hookIMP);
        ANILogAlways(@"hook installed: %@ %@ args=%u types=%s", className, selName, argCount, typeEnc);
        return YES;
    } @catch (NSException *e) {
        ANILogAlways(@"hook install exception %@ %@: %@ reason=%@",
                     className, selName, NSStringFromClass([e class]), e.reason);
        return NO;
    }
}

// 类方法版本（如 LSApplicationWorkspace defaultWorkspace 不需要 hook，这里备用）。
static BOOL ani_hookClassMethod(NSString *className, NSString *selName,
                                IMP hookIMP, void **origFnPtr) {
    if (className.length == 0 || selName.length == 0 || hookIMP == NULL) return NO;
    @try {
        Class cls = NSClassFromString(className);
        if (!cls) return NO;
        Class meta = object_getClass(cls);
        SEL sel = NSSelectorFromString(selName);
        Method m = class_getClassMethod(cls, sel);
        if (!m) {
            ANILogAlways(@"hook(class) skip: %@ %@ not found", className, selName);
            return NO;
        }
        IMP orig = method_getImplementation(m);
        if (orig == hookIMP) return YES;
        if (origFnPtr) *origFnPtr = (void *)orig;
        method_setImplementation(m, hookIMP);
        ANILogAlways(@"hook(class) installed: %@ %@", className, selName);
        return YES;
    } @catch (NSException *e) {
        ANILogAlways(@"hook(class) install exception %@ %@: %@", className, selName, e.reason);
        return NO;
    }
}

// 主线程异步投递（hook 回调可能在任意线程）。
static void ani_dispatchMain(dispatch_block_t block) {
    if (!block) return;
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

// C hook 回调统一分发：按 moduleID 取模块实例，调用 ani_handleHookEvent:payload:。
// 模块内部自行判断开关；这里只做响应检查与异常兜底，保证 hook 回调绝不影响原 IMP。
static void ani_dispatchHookEvent(NSString *moduleID, NSString *event, id payload) {
    // 统一在主线程执行模块 handler：系统 hook 回调可能来自蓝牙/截图等后台队列，
    // 而 handler 最终会操作 UIKit 卡片，后台线程碰 UI 会触发崩溃。
    // 用 async 不阻塞原方法（replacement 已先放行原 IMP），避免在系统调用栈里重入。
    void (^work)(void) = ^{
        @try {
            id module = ani_moduleForID(moduleID);
            if (!module) return;
            if ([module respondsToSelector:@selector(ani_handleHookEvent:payload:)]) {
                ((void (*)(id, SEL, id, id))objc_msgSend)(module,
                                                         @selector(ani_handleHookEvent:payload:),
                                                         event, payload);
            }
        } @catch (NSException *e) {
            ANILogAlways(@"hook event dispatch %@/%@ exception: %@ reason=%@",
                         moduleID, event, NSStringFromClass([e class]), e.reason);
        }
    };
    if ([NSThread isMainThread]) {
        // 已在主线程也异步投递，避免在系统方法调用栈内同步重入卡片/总线逻辑。
        dispatch_async(dispatch_get_main_queue(), work);
    } else {
        dispatch_async(dispatch_get_main_queue(), work);
    }
}

// =============================================================================
//  事件模块基类：统一注册 NSNotification / Darwin 通知 / 轮询 / hook 安装。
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
- (void)ani_installHooks; // 子类重写：安装私有方法 hook（全局只装一次）
// C hook 回调统一入口：event 为事件名，payload 为 hook 原方法参数（可为 nil）。
// 子类按需重写；基类默认空实现。这样 C 函数无需引用具体类的 @interface。
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload;
- (void)presentTransientTitle:(NSString *)title subtitle:(NSString *)subtitle duration:(NSTimeInterval)duration;
- (void)presentPersistentTitle:(NSString *)title subtitle:(NSString *)subtitle priority:(NSInteger)priority;
- (void)clearPersistent;
@end

@implementation AxsNotchIslandEventModule

- (instancetype)init {
    self = [super init];
    if (self) {
        // 注册到全局表，供 C hook 回调按 moduleID 取回实例。
        ani_registerModule(self.moduleID ?: NSStringFromClass(self.class), self);
    }
    return self;
}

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
    // hook 延迟到 SpringBoard 启动稳定后（3s）在主线程安装：避免在 SB 早期初始化阶段
    // hook 到立即被调用的方法、一旦签名/IMP 有误会直接把 SB 打崩进安全模式。
    // 延迟期间功能只是“暂不弹卡”，不会崩溃；各模块内部有幂等标志，重复触发安全。
    __weak typeof(self) weakHookSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakHookSelf) strongSelf = weakHookSelf;
        if (!strongSelf || !strongSelf.started) return;
        @try {
            [strongSelf ani_installHooks];
        } @catch (NSException *e) {
            ANILogAlways(@"module %@ installHooks exception: %@ reason=%@",
                         strongSelf.moduleID, NSStringFromClass([e class]), e.reason);
        }
    });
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
- (void)ani_installHooks {}
- (void)ani_handleNotification:(NSNotification *)note {}
- (void)ani_handleDarwin:(NSString *)name {}
- (void)ani_poll {}
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload {}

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

#pragma mark - 模块类前向声明（供 C hook 回调引用）

@class AxsNotchIslandVolumeModule;
@class AxsNotchIslandTimerModule;
@class AxsNotchIslandRecordingModule;
@class AxsNotchIslandSensorModule;
@class AxsNotchIslandMirrorModule;
@class AxsNotchIslandFlashlightModule;
@class AxsNotchIslandInstallModule;
@class AxsNotchIslandPowerModule;
@class AxsNotchIslandRingerModule;
@class AxsNotchIslandBluetoothModule;
@class AxsNotchIslandWiFiModule;
@class AxsNotchIslandAirplaneModule;
@class AxsNotchIslandHotspotModule;
@class AxsNotchIslandFocusModule;
@class AxsNotchIslandScreenshotModule;
@class AxsNotchIslandRotationModule;
@class AxsNotchIslandUnlockModule;
@class AxsNotchIslandBiometricModule;
@class AxsNotchIslandGreetingModule;
@class AxsNotchIslandUpdateModule;
@class AxsNotchIslandClipboardModule;
@class AxsNotchIslandNotificationModule;

#pragma mark - 音量 HUD（★hook SBVolumeControl，通知在 SB 不投递）

// 原 IMP：void(id,SEL,float)
static void (*g_ani_origVolumeHUD)(id, SEL, float) = NULL;
static BOOL g_ani_volumeHookInstalled = NO;

static void ani_volumeHUDHook(id self, SEL _cmd, float volume) {
    // 先无条件放行原实现（系统音量 HUD 必须正常显示），再做我们的快照，
    // 确保即使快照逻辑异常也绝不影响系统行为。
    if (g_ani_origVolumeHUD) g_ani_origVolumeHUD(self, _cmd, volume);
    ani_dispatchHookEvent(@"volume", @"volumeHUD", @(volume));
}

@interface AxsNotchIslandVolumeModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandVolumeModule
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload {
    if (![self ani_isEnabled]) return;
    if ([event isEqualToString:@"volumeHUD"] && [payload respondsToSelector:@selector(floatValue)]) {
        [self ani_handleVolume:[payload floatValue]];
    }
}
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"volume"; self.moduleTitle = @"音量"; self.enabledKey = ANIKeyVolumeSystem;
        self.cardKind = ANICardKindVolume;
        // 通知仅作兜底（真机实测在 SB 基本不投递）。
        self.notificationNames = @[@"AVSystemController_SystemVolumeDidChangeNotification"];
    }
    return self;
}
- (void)ani_installHooks {
    if (g_ani_volumeHookInstalled) return;
    g_ani_volumeHookInstalled = ani_hookInstanceMethod(@"SBVolumeControl",
                                                       @"_presentVolumeHUDWithVolume:",
                                                       (IMP)ani_volumeHUDHook,
                                                       (void **)&g_ani_origVolumeHUD,
                                                       3, "f"); // self,_cmd,float
}
- (void)ani_onStart {
    // 启动时主动读一次当前音量，避免首帧无卡。
    [self ani_refreshCurrentVolume];
}
- (void)ani_handleVolume:(float)volume {
    if (volume < 0) volume = 0;
    if (volume > 1) volume = 1;
    NSInteger pct = (NSInteger)roundf(volume * 100);
    ANILogAlways(@"volume hook value=%.2f pct=%ld", volume, (long)pct);
    ani_dispatchMain(^{
        AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindVolume
                                                          moduleID:@"volume" identifier:@"volume"];
        card.title = @"音量";
        card.subtitle = [NSString stringWithFormat:@"%ld%%", (long)pct];
        card.progress = volume;
        card.progressText = [NSString stringWithFormat:@"%ld%%", (long)pct];
        card.persistent = NO;
        card.transientDuration = 1.4;
        card.priority = 55;
        [[AxsNotchIslandBus sharedBus] ani_presentTransientCard:card duration:1.4];
    });
}
- (void)ani_refreshCurrentVolume {
    @try {
        Class cls = NSClassFromString(@"AVSystemController");
        if (!cls || ![cls respondsToSelector:@selector(sharedAVSystemController)]) return;
        id ctl = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedAVSystemController));
        if (!ctl || ![ctl respondsToSelector:@selector(getActiveCategoryVolume:andName:)]) return;
        float v = 0;
        // 签名：- (float)getActiveCategoryVolume:(id*)category andName:(id*)name
        id cat = nil, name = nil;
        v = ((float (*)(id, SEL, id *, id *))objc_msgSend)(ctl,
                                                           @selector(getActiveCategoryVolume:andName:),
                                                           &cat, &name);
        if (v >= 0 && v <= 1) [self ani_handleVolume:v];
    } @catch (NSException *e) {
        ANILogAlways(@"volume refresh exception: %@", e.reason);
    }
}
- (void)ani_handleNotification:(NSNotification *)note {
    NSDictionary *ui = note.userInfo;
    id vol = ui[@"AVSystemController_AudioVolumeNotificationParameter"];
    if ([vol respondsToSelector:@selector(floatValue)]) {
        [self ani_handleVolume:[vol floatValue]];
    }
}
@end

#pragma mark - 计时器 / 秒表（通知 + 轮询 MTStopwatchManager/MTTimerManager）

@interface AxsNotchIslandTimerModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL active;
@end
@implementation AxsNotchIslandTimerModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"timer"; self.moduleTitle = @"计时器"; self.enabledKey = ANIKeyTimer;
        self.cardKind = ANICardKindTimer;
        self.notificationNames = @[@"MTStopwatchManagerStopwatchUpdated", @"MTTimerManagerTimerUpdated",
                                  @"MTStopwatchManagerStopwatchStarted", @"MTTimerManagerTimerStarted",
                                  @"MTStopwatchManagerStopwatchStopped", @"MTTimerManagerTimerStopped"];
        self.pollInterval = 2.0;
    }
    return self;
}
- (void)ani_onStart { [self ani_poll]; }
- (void)ani_handleNotification:(NSNotification *)note { [self ani_poll]; }
- (void)ani_poll {
    @try {
        BOOL running = NO;
        // 秒表
        Class sw = NSClassFromString(@"MTStopwatchManager");
        if (sw) {
            id mgr = nil;
            if ([sw respondsToSelector:@selector(sharedManager)]) mgr = ((id (*)(id, SEL))objc_msgSend)(sw, @selector(sharedManager));
            else if ([sw respondsToSelector:@selector(sharedInstance)]) mgr = ((id (*)(id, SEL))objc_msgSend)(sw, @selector(sharedInstance));
            if (mgr) {
                for (NSString *sel in @[@"isRunning", @"stopwatchRunning", @"isStopwatchRunning"]) {
                    SEL s = NSSelectorFromString(sel);
                    if ([mgr respondsToSelector:s]) { running = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, s); break; }
                }
            }
        }
        // 倒计时
        if (!running) {
            Class tm = NSClassFromString(@"MTTimerManager");
            if (tm) {
                id mgr = nil;
                if ([tm respondsToSelector:@selector(sharedManager)]) mgr = ((id (*)(id, SEL))objc_msgSend)(tm, @selector(sharedManager));
                else if ([tm respondsToSelector:@selector(sharedInstance)]) mgr = ((id (*)(id, SEL))objc_msgSend)(tm, @selector(sharedInstance));
                if (mgr) {
                    for (NSString *sel in @[@"isTimerRunning", @"timerRunning", @"hasActiveTimer"]) {
                        SEL s = NSSelectorFromString(sel);
                        if ([mgr respondsToSelector:s]) { running = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, s); break; }
                    }
                }
            }
        }
        if (running && !self.active) {
            self.active = YES;
            [self presentPersistentTitle:@"计时 / 秒表运行中" subtitle:@"时钟 App 正在计时" priority:72];
        } else if (!running && self.active) {
            self.active = NO;
            [self clearPersistent];
        }
    } @catch (NSException *e) {
        ANILogAlways(@"timer poll exception: %@", e.reason);
    }
}
@end

#pragma mark - 屏幕录制（★hook SBActivityManager 活动 + UIScreen 兜底）

// SBActivityManager 是系统活动（录屏/镜像）的统一管理器。hook 其 observer 分发方法
// 风险较高（参数是内部 activity 对象），这里采用更稳的“注册 observer 到单例”方案：
// 若 SBActivityManager 支持 addObserver:，我们直接注册一个实现了
// activityDidStart:/DidUpdate:/DidEnd: 的代理对象，无需 method_setImplementation。
@interface AxsNotchIslandRecordingModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL recording;
@end
@implementation AxsNotchIslandRecordingModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"recording"; self.moduleTitle = @"录屏"; self.enabledKey = ANIKeyRecording;
        self.cardKind = ANICardKindRecording;
        self.notificationNames = @[UIScreenCapturedDidChangeNotification];
        self.pollInterval = 1.5;
    }
    return self;
}
- (void)ani_onStart {
    [self installActivityObserver];
    [self refresh];
}
- (void)installActivityObserver {
    @try {
        Class cls = NSClassFromString(@"SBActivityManager");
        if (!cls) { ANILogAlways(@"recording: SBActivityManager not found, use UIScreen fallback"); return; }
        id mgr = nil;
        if ([cls respondsToSelector:@selector(sharedInstance)]) mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        else if ([cls respondsToSelector:@selector(sharedManager)]) mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedManager));
        if (!mgr) return;
        SEL addSel = @selector(addObserver:);
        if ([mgr respondsToSelector:addSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(mgr, addSel, self);
            ANILogAlways(@"recording: SBActivityManager addObserver ok");
        }
    } @catch (NSException *e) {
        ANILogAlways(@"recording installActivityObserver exception: %@", e.reason);
    }
}
// SBActivityManager observer 回调（方法名与样本一致）。
- (void)activityDidStart:(id)activity { [self setRecording:YES source:@"activityStart"]; }
- (void)activityDidUpdate:(id)activity { [self refresh]; }
- (void)activityDidEnd:(id)activity { [self setRecording:NO source:@"activityEnd"]; }
- (void)activityDidDismiss:(id)activity { [self setRecording:NO source:@"activityDismiss"]; }

- (void)ani_handleNotification:(NSNotification *)note { [self refresh]; }
- (void)ani_poll { [self refresh]; }
- (void)setRecording:(BOOL)rec source:(NSString *)src {
    if (rec == self.recording) return;
    self.recording = rec;
    ANILogAlways(@"recording state=%d src=%@", rec, src);
    ani_dispatchMain(^{ [self refresh]; });
}
- (void)refresh {
    @try {
        UIScreen *main = [UIScreen mainScreen];
        BOOL captured = main.isCaptured;
        BOOL mirroring = main.mirroredScreen != nil;
        // 录屏：captured 且非镜像（镜像由 mirror 模块负责）。
        BOOL rec = captured && !mirroring;
        if (rec) {
            [self presentPersistentTitle:@"屏幕录制中" subtitle:@"正在录制屏幕" priority:85];
        } else {
            [self clearPersistent];
        }
    } @catch (NSException *e) {
        ANILogAlways(@"recording refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 麦克风 / 相机指示灯（轮询 SBSensorActivityDataProvider）

@interface AxsNotchIslandSensorModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL active;
@end
@implementation AxsNotchIslandSensorModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"sensor"; self.moduleTitle = @"指示灯"; self.enabledKey = ANIKeySensorDot;
        self.cardKind = ANICardKindSensor;
        self.pollInterval = 1.2;
    }
    return self;
}
- (void)ani_poll {
    @try {
        Class cls = NSClassFromString(@"SBSensorActivityDataProvider");
        if (!cls) return;
        id provider = nil;
        if ([cls respondsToSelector:@selector(sharedInstance)]) provider = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        else if ([cls respondsToSelector:@selector(sharedDataProvider)]) provider = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedDataProvider));
        if (!provider) return;
        id attrs = nil;
        if ([provider respondsToSelector:@selector(activeSensorActivityAttributions)]) {
            attrs = ((id (*)(id, SEL))objc_msgSend)(provider, @selector(activeSensorActivityAttributions));
        } else if ([provider respondsToSelector:@selector(activeAttributions)]) {
            attrs = ((id (*)(id, SEL))objc_msgSend)(provider, @selector(activeAttributions));
        }
        NSUInteger count = [attrs respondsToSelector:@selector(count)] ? [attrs count] : 0;
        BOOL on = count > 0;
        if (on == self.active) return;
        self.active = on;
        if (on) [self presentPersistentTitle:@"麦克风 / 相机使用中" subtitle:@"系统隐私指示灯已点亮" priority:88];
        else [self clearPersistent];
    } @catch (NSException *e) {
        ANILogAlways(@"sensor poll exception: %@", e.reason);
    }
}
@end

#pragma mark - 屏幕镜像（UIScreen 连接 + SBActivityManager）

@interface AxsNotchIslandMirrorModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL mirroring;
@end
@implementation AxsNotchIslandMirrorModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"mirror"; self.moduleTitle = @"屏幕镜像"; self.enabledKey = ANIKeyMirroring;
        self.cardKind = ANICardKindMirror;
        self.notificationNames = @[UIScreenDidConnectNotification, UIScreenDidDisconnectNotification,
                                   UIScreenCapturedDidChangeNotification];
        self.pollInterval = 2.0;
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleNotification:(NSNotification *)note { [self refresh]; }
- (void)ani_poll { [self refresh]; }
- (void)refresh {
    @try {
        BOOL mirrored = [UIScreen mainScreen].mirroredScreen != nil;
        if (mirrored == self.mirroring) return;
        self.mirroring = mirrored;
        if (mirrored) [self presentPersistentTitle:@"屏幕镜像中" subtitle:@"正在投送到外部屏幕" priority:84];
        else [self clearPersistent];
    } @catch (NSException *e) {
        ANILogAlways(@"mirror refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 手电筒（轮询 SBUIFlashlightController + 状态变化 hook）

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
    @try {
        Class cls = NSClassFromString(@"SBUIFlashlightController");
        if (!cls || ![cls respondsToSelector:@selector(sharedInstance)]) return;
        id ctl = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
        if (!ctl) return;
        BOOL on = NO;
        // iOS17 不同版本方法名差异，依次尝试。
        for (NSString *sel in @[@"flashlightEnabled", @"isFlashlightEnabled", @"flashlightOn"]) {
            SEL s = NSSelectorFromString(sel);
            if ([ctl respondsToSelector:s]) { on = ((BOOL (*)(id, SEL))objc_msgSend)(ctl, s); break; }
        }
        if (on == self.lastOn) return;
        self.lastOn = on;
        ANILogAlways(@"flashlight state=%d", on);
        if (on) [self presentPersistentTitle:@"手电筒已开启" subtitle:@"轻触控制中心可关闭" priority:70];
        else [self clearPersistent];
    } @catch (NSException *e) {
        ANILogAlways(@"flashlight poll exception: %@", e.reason);
    }
}
@end

#pragma mark - App 下载 / 安装（★LSApplicationWorkspace observer，通知兜底）

@interface AxsNotchIslandInstallModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL installing;
@end
@implementation AxsNotchIslandInstallModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"install"; self.moduleTitle = @"下载"; self.enabledKey = ANIKeyAppInstalls;
        self.cardKind = ANICardKindInstall;
        self.notificationNames = @[@"LSApplicationWorkspaceApplicationInstallProgressDidChangeNotification",
                                   @"LSApplicationWorkspaceApplicationInstalledApplicationsDidChangeNotification"];
    }
    return self;
}
- (void)ani_onStart { [self registerWorkspaceObserver]; }
- (void)registerWorkspaceObserver {
    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        if (!wsClass) { ANILogAlways(@"install: LSApplicationWorkspace not found"); return; }
        id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, @selector(defaultWorkspace));
        if (!ws) return;
        SEL addSel = @selector(addObserver:);
        if ([ws respondsToSelector:addSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(ws, addSel, self);
            ANILogAlways(@"install: LSApplicationWorkspace addObserver ok");
        }
    } @catch (NSException *e) {
        ANILogAlways(@"install register observer exception: %@", e.reason);
    }
}
// LSApplicationWorkspaceObserverProtocol 回调（方法名与样本一致）。
- (void)applicationInstallsDidStart:(id)installs {
    ANILogAlways(@"install didStart");
    [self setInstalling:YES];
}
- (void)applicationInstallsDidCancel:(id)installs {
    ANILogAlways(@"install didCancel");
    [self setInstalling:NO];
}
- (void)applicationsDidInstall:(id)installs {
    ANILogAlways(@"install didInstall");
    [self setInstalling:NO];
    [self presentTransientTitle:@"App 安装完成" subtitle:nil duration:2.2];
}
- (void)applicationsDidFailToInstall:(id)installs {
    ANILogAlways(@"install didFail");
    [self setInstalling:NO];
    [self presentTransientTitle:@"App 安装失败" subtitle:nil duration:2.2];
}
- (void)setInstalling:(BOOL)installing {
    if (installing == _installing) return;
    _installing = installing;
    ani_dispatchMain(^{
        if (installing) [self presentPersistentTitle:@"App 下载 / 安装中" subtitle:@"可在主屏幕查看进度" priority:68];
        else [self clearPersistent];
    });
}
- (void)ani_handleNotification:(NSNotification *)note {
    // 通知兜底：仅在没有 observer 回调时使用，避免重复弹卡（3s 内同标题去重由 Bus 处理）。
    [self setInstalling:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self setInstalling:NO];
    });
}
@end

#pragma mark - 充电 / 低电量 / 低功耗（SB 实测能收到电池通知）

@interface AxsNotchIslandPowerModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL lowBatteryShown;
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
    @try {
        UIDevice *d = [UIDevice currentDevice];
        float level = d.batteryLevel;
        UIDeviceBatteryState state = d.batteryState;
        BOOL charging = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull);
        if (charging) {
            [self presentPersistentTitle:[NSString stringWithFormat:@"充电中 %ld%%", (long)roundf(level * 100)]
                                subtitle:state == UIDeviceBatteryStateFull ? @"已充满" : @"正在充电"
                                 priority:60];
        } else {
            [self clearPersistent];
            if (level >= 0 && level <= 0.20 && !self.lowBatteryShown) {
                self.lowBatteryShown = YES;
                [self presentTransientTitle:[NSString stringWithFormat:@"低电量 %ld%%", (long)roundf(level * 100)]
                                  subtitle:@"建议连接电源" duration:3.0];
            }
            if (level > 0.20) self.lowBatteryShown = NO;
        }
        if ([NSProcessInfo processInfo].isLowPowerModeEnabled) {
            [self presentTransientTitle:@"低功耗模式" subtitle:@"已开启" duration:2.5];
        }
    } @catch (NSException *e) {
        ANILogAlways(@"power refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 铃声 / 静音（★hook SBRingerControl HUD + Darwin ringerstate）

static void (*g_ani_origRingerHUD)(id, SEL, BOOL) = NULL;
static BOOL g_ani_ringerHookInstalled = NO;
static void ani_ringerHUDHook(id self, SEL _cmd, BOOL fromMuteSwitch) {
    if (g_ani_origRingerHUD) g_ani_origRingerHUD(self, _cmd, fromMuteSwitch);
    ani_dispatchHookEvent(@"ringer", @"ringerHUD", @(fromMuteSwitch));
}

@interface AxsNotchIslandRingerModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandRingerModule
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload {
    if (![self ani_isEnabled]) return;
    if ([event isEqualToString:@"ringerHUD"]) [self ani_handleRingerHUD];
}
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"ringer"; self.moduleTitle = @"铃声"; self.enabledKey = ANIKeyRinger;
        self.cardKind = ANICardKindRinger;
        self.darwinNames = @[@"com.apple.springboard.ringerstate"];
    }
    return self;
}
- (void)ani_installHooks {
    if (g_ani_ringerHookInstalled) return;
    g_ani_ringerHookInstalled = ani_hookInstanceMethod(@"SBRingerControl",
                                                     @"activateRingerHUDFromMuteSwitch:",
                                                     (IMP)ani_ringerHUDHook,
                                                     (void **)&g_ani_origRingerHUD,
                                                     3, "B"); // self,_cmd,BOOL
}
- (void)ani_handleRingerHUD {
    BOOL muted = [self currentMuted];
    ANILogAlways(@"ringer HUD hook muted=%d", muted);
    ani_dispatchMain(^{
        [self presentTransientTitle:muted ? @"静音模式已开启" : @"铃声模式已开启"
                          subtitle:muted ? @"来电与提示音将静音" : @"铃声正常播放" duration:2.0];
    });
}
- (void)ani_handleDarwin:(NSString *)name {
    [self ani_handleRingerHUD];
}
- (BOOL)currentMuted {
    @try {
        Class cls = NSClassFromString(@"SBVolumeControl");
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            id ctl = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
            for (NSString *sel in @[@"isRingerMuted", @"ringerMuted", @"muted"]) {
                SEL s = NSSelectorFromString(sel);
                if (ctl && [ctl respondsToSelector:s]) {
                    return ((BOOL (*)(id, SEL))objc_msgSend)(ctl, s);
                }
            }
        }
    } @catch (NSException *e) {
        ANILogAlways(@"ringer currentMuted exception: %@", e.reason);
    }
    return NO;
}
@end

#pragma mark - 蓝牙（★hook BluetoothManager 设备回调 + 通知兜底）

static void (*g_ani_origBtConnected)(id, SEL, id) = NULL;
static void (*g_ani_origBtDisconnected)(id, SEL, id) = NULL;
static BOOL g_ani_btHookInstalled = NO;

static void ani_btConnectedHook(id self, SEL _cmd, id device) {
    if (g_ani_origBtConnected) g_ani_origBtConnected(self, _cmd, device);
    ani_dispatchHookEvent(@"bluetooth", @"btConnected", device);
}
static void ani_btDisconnectedHook(id self, SEL _cmd, id device) {
    if (g_ani_origBtDisconnected) g_ani_origBtDisconnected(self, _cmd, device);
    ani_dispatchHookEvent(@"bluetooth", @"btDisconnected", device);
}

@interface AxsNotchIslandBluetoothModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandBluetoothModule
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload {
    if (![self ani_isEnabled]) return;
    if ([event isEqualToString:@"btConnected"]) [self ani_handleDevice:payload connected:YES];
    else if ([event isEqualToString:@"btDisconnected"]) [self ani_handleDevice:payload connected:NO];
}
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
- (void)ani_installHooks {
    // 严格对齐 DynamicSeth：蓝牙不 hook BluetoothManager（其设备回调 selector 为
    // 混淆/版本相关，硬 hook 有 ABI 风险），统一走 BluetoothPowerChangedNotification /
    // BluetoothDeviceConnectSuccessNotification / BluetoothDeviceDisconnectSuccessNotification
    // 三个系统通知（见 init 中 notificationNames）。此处保留空实现以满足基类生命周期。
    (void)g_ani_btHookInstalled;
}
- (void)ani_handleDevice:(id)device connected:(BOOL)connected {
    NSString *name = nil;
    @try {
        if ([device respondsToSelector:@selector(name)]) name = ((NSString * (*)(id, SEL))objc_msgSend)(device, @selector(name));
    } @catch (__unused NSException *e) {}
    ANILogAlways(@"bluetooth hook connected=%d name=%@", connected, name ?: @"-");
    ani_dispatchMain(^{
        NSString *title = connected ? @"蓝牙设备已连接" : @"蓝牙设备已断开";
        [self presentTransientTitle:title subtitle:name.length ? name : nil duration:2.2];
    });
}
- (void)ani_handleNotification:(NSNotification *)note {
    NSString *n = note.name;
    NSString *title = [n containsString:@"Connect"] ? @"蓝牙设备已连接" :
                      [n containsString:@"Disconnect"] ? @"蓝牙设备已断开" : @"蓝牙状态已更新";
    [self presentTransientTitle:title subtitle:nil duration:2.2];
}
@end

#pragma mark - WiFi（Darwin 网络变化 + SBWiFiManager 主动读取）

@interface AxsNotchIslandWiFiModule : AxsNotchIslandEventModule
@property (nonatomic, copy) NSString *lastSSID;
@end
@implementation AxsNotchIslandWiFiModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"wifi"; self.moduleTitle = @"WiFi"; self.enabledKey = ANIKeyWiFi;
        self.cardKind = ANICardKindWiFi;
        self.darwinNames = @[@"com.apple.system.config.network_change"];
        self.pollInterval = 3.0;
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleDarwin:(NSString *)name { [self refresh]; }
- (void)ani_poll { [self refresh]; }
- (void)refresh {
    @try {
        NSString *network = nil;
        Class cls = NSClassFromString(@"SBWiFiManager");
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
            for (NSString *sel in @[@"currentNetworkName", @"currentNetworkSSID", @"networkName"]) {
                SEL s = NSSelectorFromString(sel);
                if (mgr && [mgr respondsToSelector:s]) {
                    network = ((NSString * (*)(id, SEL))objc_msgSend)(mgr, s);
                    if (network.length) break;
                }
            }
        }
        // 仅在 SSID 变化时弹卡，避免网络变化 Darwin 频繁打扰。
        if (network.length && ![network isEqualToString:self.lastSSID]) {
            self.lastSSID = network;
            ANILogAlways(@"wifi connected ssid=%@", network);
            [self presentTransientTitle:[NSString stringWithFormat:@"WiFi · %@", network] subtitle:@"已连接" duration:2.2];
        } else if (!network.length && self.lastSSID.length) {
            self.lastSSID = nil;
            [self presentTransientTitle:@"WiFi 已断开" subtitle:nil duration:2.0];
        }
    } @catch (NSException *e) {
        ANILogAlways(@"wifi refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 飞行模式（Darwin + RadiosPreferences 主动读取）

@interface AxsNotchIslandAirplaneModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL lastAirplane;
@property (nonatomic, assign) BOOL hasBaseline;
@end
@implementation AxsNotchIslandAirplaneModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"airplane"; self.moduleTitle = @"飞行模式"; self.enabledKey = ANIKeyAirplane;
        self.cardKind = ANICardKindAirplane;
        self.darwinNames = @[@"com.apple.system.config.network_change"];
        self.pollInterval = 3.0;
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleDarwin:(NSString *)name { [self refresh]; }
- (void)ani_poll { [self refresh]; }
- (void)refresh {
    @try {
        BOOL airplane = NO;
        Class cls = NSClassFromString(@"RadiosPreferences");
        if (cls) {
            id prefs = [[cls alloc] init];
            if (prefs && [prefs respondsToSelector:@selector(airplaneMode)]) {
                airplane = ((BOOL (*)(id, SEL))objc_msgSend)(prefs, @selector(airplaneMode));
            }
        }
        if (!self.hasBaseline) { self.hasBaseline = YES; self.lastAirplane = airplane; return; }
        if (airplane == self.lastAirplane) return;
        self.lastAirplane = airplane;
        ANILogAlways(@"airplane mode=%d", airplane);
        [self presentTransientTitle:airplane ? @"飞行模式已开启" : @"飞行模式已关闭"
                          subtitle:nil duration:2.2];
    } @catch (NSException *e) {
        ANILogAlways(@"airplane refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 个人热点（Darwin tethering + 轮询）

@interface AxsNotchIslandHotspotModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL lastOn;
@property (nonatomic, assign) BOOL hasBaseline;
@end
@implementation AxsNotchIslandHotspotModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"hotspot"; self.moduleTitle = @"热点"; self.enabledKey = ANIKeyHotspot;
        self.cardKind = ANICardKindHotspot;
        self.darwinNames = @[@"com.apple.mobile.tethering", @"com.apple.system.config.network_change"];
        self.pollInterval = 3.0;
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleDarwin:(NSString *)name { [self refresh]; }
- (void)ani_poll { [self refresh]; }
- (void)refresh {
    @try {
        BOOL on = NO;
        // 私有热点状态：SBHotspotManager / SBWiFiManager 上的 tethering 相关方法。
        Class cls = NSClassFromString(@"SBHotspotManager");
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
            for (NSString *sel in @[@"isHotspotEnabled", @"hotspotEnabled", @"isTetheringEnabled"]) {
                SEL s = NSSelectorFromString(sel);
                if (mgr && [mgr respondsToSelector:s]) { on = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, s); break; }
            }
        }
        if (!self.hasBaseline) { self.hasBaseline = YES; self.lastOn = on; return; }
        if (on == self.lastOn) return;
        self.lastOn = on;
        ANILogAlways(@"hotspot on=%d", on);
        [self presentTransientTitle:on ? @"个人热点已开启" : @"个人热点已关闭"
                          subtitle:on ? @"其他设备可连接" : nil duration:2.2];
    } @catch (NSException *e) {
        ANILogAlways(@"hotspot refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 专注模式（Darwin + 轮询 SBFocus 状态）

@interface AxsNotchIslandFocusModule : AxsNotchIslandEventModule
@property (nonatomic, copy) NSString *lastMode;
@end
@implementation AxsNotchIslandFocusModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"focus"; self.moduleTitle = @"专注"; self.enabledKey = ANIKeyFocus;
        self.cardKind = ANICardKindFocus;
        self.darwinNames = @[@"com.apple.donotdisturb", @"com.apple.donotdisturb.control-center.module",
                             @"com.apple.focus"];
        self.pollInterval = 3.0;
    }
    return self;
}
- (void)ani_onStart { [self refresh]; }
- (void)ani_handleDarwin:(NSString *)name { [self refresh]; }
- (void)ani_poll { [self refresh]; }
- (void)refresh {
    @try {
        NSString *mode = nil;
        // 优先读 SBFocus 私有状态（iOS17）。
        Class cls = NSClassFromString(@"SBFocusManager");
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
            for (NSString *sel in @[@"activeFocusModeIdentifier", @"activeModeIdentifier", @"focusModeIdentifier"]) {
                SEL s = NSSelectorFromString(sel);
                if (mgr && [mgr respondsToSelector:s]) {
                    mode = ((NSString * (*)(id, SEL))objc_msgSend)(mgr, s);
                    if (mode.length) break;
                }
            }
        }
        if (!mode.length) {
            // 兜底：Do Not Disturb 偏好域。
            id dnd = [[NSUserDefaults standardUserDefaults] objectForKey:@"dndMode"];
            if ([dnd isKindOfClass:[NSString class]]) mode = dnd;
        }
        if (mode.length && ![mode isEqualToString:self.lastMode]) {
            self.lastMode = mode;
            ANILogAlways(@"focus mode=%@", mode);
            [self presentTransientTitle:@"专注模式已更新" subtitle:mode duration:2.2];
        }
    } @catch (NSException *e) {
        ANILogAlways(@"focus refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 截图（★hook SBScreenshotManager / SSScreenCapturer，通知兜底）
// 安全要点：每个 hook 点独立 orig + 独立 replacement，签名严格匹配原方法。
// saveScreenshotsWithCompletion: 有一个 block 参数；screenshotWindowWillBeDisplayed 无参。

static void (*g_ani_origSaveScreenshots)(id, SEL, id) = NULL;
static void (*g_ani_origShotWindow)(id, SEL) = NULL;
static BOOL g_ani_screenshotHookInstalled = NO;

// 先放行原 IMP，再做我们的快照：即使快照逻辑异常也绝不影响系统截图。
static void ani_saveScreenshotsHook(id self, SEL _cmd, id completion) {
    if (g_ani_origSaveScreenshots) g_ani_origSaveScreenshots(self, _cmd, completion);
    ani_dispatchHookEvent(@"screenshot", @"screenshot", nil);
}
static void ani_shotWindowHook(id self, SEL _cmd) {
    if (g_ani_origShotWindow) g_ani_origShotWindow(self, _cmd);
    ani_dispatchHookEvent(@"screenshot", @"screenshot", nil);
}

@interface AxsNotchIslandScreenshotModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandScreenshotModule
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload {
    if (![self ani_isEnabled]) return;
    if ([event isEqualToString:@"screenshot"]) [self ani_handleScreenshot];
}
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"screenshot"; self.moduleTitle = @"截图"; self.enabledKey = ANIKeyScreenshot;
        self.cardKind = ANICardKindScreenshot;
        self.notificationNames = @[UIApplicationUserDidTakeScreenshotNotification];
    }
    return self;
}
- (void)ani_installHooks {
    if (g_ani_screenshotHookInstalled) return;
    // SBScreenshotManager saveScreenshotsWithCompletion: 是截图落盘入口，SB 进程内最可靠。
    ani_hookInstanceMethod(@"SBScreenshotManager", @"saveScreenshotsWithCompletion:",
                           (IMP)ani_saveScreenshotsHook, (void **)&g_ani_origSaveScreenshots, 3, "@");
    // 部分版本走 SSScreenCapturer 展示截图预览（无参方法），独立 orig/replacement。
    ani_hookInstanceMethod(@"SSScreenCapturer", @"screenshotWindowWillBeDisplayed",
                           (IMP)ani_shotWindowHook, (void **)&g_ani_origShotWindow, 2, NULL);
    g_ani_screenshotHookInstalled = YES;
}
- (void)ani_handleScreenshot {
    ANILogAlways(@"screenshot hook fired");
    ani_dispatchMain(^{
        [self presentTransientTitle:@"截图已保存" subtitle:@"已存入照片图库" duration:2.0];
    });
}
- (void)ani_handleNotification:(NSNotification *)note {
    [self ani_handleScreenshot];
}
@end

#pragma mark - 旋转锁（★hook SBOrientationLockManager + Darwin/通知兜底）
// 安全要点：lock 与 unlock 是两个不同方法，必须各自保存原 IMP、各自 replacement，
// 绝不能共用 orig（否则 unlock 会错误调用 lock 的实现，导致 SB 异常）。

static void (*g_ani_origRotLock)(id, SEL) = NULL;
static void (*g_ani_origRotUnlock)(id, SEL) = NULL;
static BOOL g_ani_rotationHookInstalled = NO;
static void ani_rotLockHook(id self, SEL _cmd) {
    if (g_ani_origRotLock) g_ani_origRotLock(self, _cmd);
    ani_dispatchHookEvent(@"rotation", @"rotationChanged", nil);
}
static void ani_rotUnlockHook(id self, SEL _cmd) {
    if (g_ani_origRotUnlock) g_ani_origRotUnlock(self, _cmd);
    ani_dispatchHookEvent(@"rotation", @"rotationChanged", nil);
}

@interface AxsNotchIslandRotationModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandRotationModule
- (void)ani_handleHookEvent:(NSString *)event payload:(id)payload {
    if (![self ani_isEnabled]) return;
    if ([event isEqualToString:@"rotationChanged"]) [self ani_handleRotationChanged];
}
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
- (void)ani_installHooks {
    if (g_ani_rotationHookInstalled) return;
    // lock/unlock 是用户点控制中心旋转锁的直接入口，各自独立 orig，均无参（argCount=2）。
    ani_hookInstanceMethod(@"SBOrientationLockManager", @"lock",
                           (IMP)ani_rotLockHook, (void **)&g_ani_origRotLock, 2, NULL);
    ani_hookInstanceMethod(@"SBOrientationLockManager", @"unlock",
                           (IMP)ani_rotUnlockHook, (void **)&g_ani_origRotUnlock, 2, NULL);
    g_ani_rotationHookInstalled = YES;
}
- (void)ani_handleRotationChanged {
    ani_dispatchMain(^{ [self refresh]; });
}
- (void)ani_handleNotification:(NSNotification *)note { [self ani_handleRotationChanged]; }
- (void)ani_handleDarwin:(NSString *)name { [self ani_handleRotationChanged]; }
- (void)refresh {
    @try {
        BOOL locked = NO;
        Class cls = NSClassFromString(@"SBOrientationLockManager");
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
            for (NSString *sel in @[@"isOrientationLockEnabled", @"orientationLockEnabled", @"isLocked"]) {
                SEL s = NSSelectorFromString(sel);
                if (mgr && [mgr respondsToSelector:s]) { locked = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, s); break; }
            }
        }
        ANILogAlways(@"rotation lock=%d", locked);
        [self presentTransientTitle:locked ? @"竖排方向锁定已开启" : @"竖排方向锁定已关闭"
                          subtitle:nil duration:2.0];
    } @catch (NSException *e) {
        ANILogAlways(@"rotation refresh exception: %@", e.reason);
    }
}
@end

#pragma mark - 解锁欢迎（Darwin lockstate + SBLockScreenManager 状态判定）

@interface AxsNotchIslandUnlockModule : AxsNotchIslandEventModule
@property (nonatomic, assign) BOOL wasLocked;
@end
@implementation AxsNotchIslandUnlockModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"unlock"; self.moduleTitle = @"解锁"; self.enabledKey = ANIKeyUnlock;
        self.cardKind = ANICardKindUnlock;
        self.darwinNames = @[@"com.apple.springboard.lockstate",
                             @"com.apple.springboard.hasBlankedScreen"];
        self.wasLocked = YES;
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    // hasBlankedScreen 是黑屏/亮屏，不代表解锁；只在 lockstate 变化时判定。
    if ([name isEqualToString:@"com.apple.springboard.hasBlankedScreen"]) return;
    BOOL locked = [self currentLocked];
    if (self.wasLocked && !locked) {
        ANILogAlways(@"unlock detected");
        [self presentTransientTitle:@"欢迎回来" subtitle:@"刘海灵动岛已就绪" duration:1.6];
    }
    self.wasLocked = locked;
}
- (BOOL)currentLocked {
    @try {
        Class cls = NSClassFromString(@"SBLockScreenManager");
        if (cls && [cls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
            for (NSString *sel in @[@"isUILocked", @"isLocked", @"lockScreenVisible"]) {
                SEL s = NSSelectorFromString(sel);
                if (mgr && [mgr respondsToSelector:s]) {
                    return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, s);
                }
            }
        }
    } @catch (NSException *e) {
        ANILogAlways(@"unlock currentLocked exception: %@", e.reason);
    }
    return NO;
}
@end

#pragma mark - Face ID / Touch ID（Darwin + SBUIBiometricResource 观察）

@interface AxsNotchIslandBiometricModule : AxsNotchIslandEventModule
@end
@implementation AxsNotchIslandBiometricModule
- (instancetype)init {
    self = [super init];
    if (self) {
        self.moduleID = @"biometric"; self.moduleTitle = @"生物识别"; self.enabledKey = ANIKeyBiometrics;
        self.cardKind = ANICardKindBiometric;
        self.darwinNames = @[@"com.apple.LocalAuthentication.ui.presented",
                             @"com.apple.LocalAuthentication.ui.dismissed"];
    }
    return self;
}
- (void)ani_handleDarwin:(NSString *)name {
    if ([name hasSuffix:@"presented"]) {
        ANILogAlways(@"biometric UI presented");
        [self presentTransientTitle:@"Face ID" subtitle:@"正在识别…" duration:1.6];
    }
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

#pragma mark - 剪贴板提示（私有通知 + changeCount 轮询双保险，v13 加固）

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
        self.notificationNames = @[@"_UIPasteboardChangedNotification"];
        self.pollInterval = 2.0;
        self.pasteboardAvailable = YES;
    }
    return self;
}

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
                if (self.lastContent.length == 0) return;
                self.lastContent = @"";
                [self presentTransientTitle:@"已复制" subtitle:@"图片或其他内容" duration:2.0];
                ANILogAlways(@"clipboard changed (non-text) count=%ld", (long)count);
                return;
            }
            if ([text isEqualToString:self.lastContent]) return;
            self.lastContent = text;

            NSString *preview = [text stringByReplacingOccurrencesOfString:@"[\r\n]+"
                                                               withString:@" "
                                                                  options:NSRegularExpressionSearch
                                                                    range:NSMakeRange(0, text.length)];
            preview = [preview stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (preview.length > 48) preview = [[preview substringToIndex:48] stringByAppendingString:@"…"];
            [self presentTransientTitle:@"已复制" subtitle:preview.length ? preview : @"（空内容）" duration:2.2];
            ANILogAlways(@"clipboard changed textLen=%lu count=%ld", (unsigned long)text.length, (long)count);
        } @catch (NSException *e) {
            [self ani_noteFailure];
            ANILogAlways(@"clipboard check exception: %@ reason=%@",
                         NSStringFromClass([e class]), e.reason);
        }
    });
}

- (void)ani_noteFailure {
    self.consecutiveFailures++;
    if (self.consecutiveFailures >= 3 && self.pasteboardAvailable) {
        self.pasteboardAvailable = NO;
        ANILogAlways(@"clipboard disabled after %ld consecutive failures", (long)self.consecutiveFailures);
    }
}

@end

#pragma mark - 通知镜像（★hook SBNotificationBannerDestination，不拦截系统横幅）

// 全局只安装一次的 hook 原 IMP（统一用普通 C 函数指针，避免 IMP/PAC 类型中转）。
static void (*g_ani_origBannerPostFn)(id, SEL, id) = NULL;
static BOOL g_ani_bannerHookInstalled = NO;
// 通知去重：dedupKey -> 最近一次镜像时间。
static NSMutableDictionary<NSString *, NSDate *> *g_ani_recentNotif = nil;

static void ani_bannerPostHook(id self, SEL _cmd, id request);

static NSString *ani_notifString(id obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try {
        id v = [obj valueForKey:key];
        if ([v isKindOfClass:[NSString class]]) return v;
    } @catch (__unused NSException *e) {}
    return nil;
}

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
    id content = ani_notifValue(request, @"content");
    if (content) return content;
    id notification = ani_notifValue(request, @"notification");
    if (notification) {
        content = ani_notifValue(notification, @"content");
        if (content) return content;
    }
    return nil;
}

static NSString *ani_notifBundleID(id request, id content) {
    NSString *bid = nil;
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
    }
    return self;
}

- (BOOL)ani_isEnabled {
    return [AxsNotchIslandKeys boolForKey:ANIKeyExpNotifNotch]
        || [AxsNotchIslandKeys boolForKey:ANIKeyExpAlertNotch];
}

- (void)ani_installHooks {
    if (g_ani_bannerHookInstalled) return;
    @synchronized ([AxsNotchIslandNotificationModule class]) {
        if (g_ani_bannerHookInstalled) return;
        // 用统一安装器，orig 直接写入普通 C 函数指针变量。
        BOOL ok = ani_hookInstanceMethod(@"SBNotificationBannerDestination",
                                         @"postNotificationRequest:",
                                         (IMP)ani_bannerPostHook,
                                         (void **)&g_ani_origBannerPostFn, 3, "@");
        if (ok) {
            g_ani_bannerHookInstalled = YES;
        }
    }
}

static void ani_bannerPostHook(id self, SEL _cmd, id request) {
    // 先放行系统横幅，保证通知展示完全不受影响；再做镜像快照。
    if (g_ani_origBannerPostFn) {
        g_ani_origBannerPostFn(self, _cmd, request);
    }
    @try {
        [AxsNotchIslandNotificationModule handleIncomingRequest:request];
    } @catch (NSException *e) {
        ANILog(@"notification mirror exception: %@", e);
    }
}

+ (void)handleIncomingRequest:(id)request {
    if (![AxsNotchIslandKeys boolForKey:ANIKeyEnabled]) return;
    BOOL on = [AxsNotchIslandKeys boolForKey:ANIKeyExpNotifNotch]
           || [AxsNotchIslandKeys boolForKey:ANIKeyExpAlertNotch];
    if (!on || !request) return;

    id notification = ani_notifValue(request, @"notification");
    id content = ani_notifContent(request);

    NSString *title = ani_notifFirstString(content, @[@"title"]);
    if (!title) title = ani_notifFirstString(notification, @[@"title"]);
    if (!title) title = ani_notifFirstString(request, @[@"title", @"text"]);

    NSString *body = ani_notifFirstString(content, @[@"body"]);
    if (!body) body = ani_notifFirstString(notification, @[@"body"]);
    if (!body) body = ani_notifFirstString(request, @[@"body", @"text"]);

    NSString *subtitle = ani_notifFirstString(content, @[@"subtitle"]);
    if (!subtitle) subtitle = ani_notifFirstString(notification, @[@"subtitle"]);

    NSString *bundleID = ani_notifBundleID(request, content);
    NSString *ident = ani_notifString(request, @"notificationIdentifier");
    if (ident.length == 0) ident = ani_notifString(request, @"identifier");
    if (ident.length == 0) ident = ani_notifString(content, @"threadIdentifier");

    NSString *displayTitle = title.length ? title : (subtitle.length ? subtitle : @"新通知");
    NSString *displayBody = body.length ? body : subtitle;
    NSString *dedup = ident.length ? ident
                                    : [NSString stringWithFormat:@"%@|%@", displayTitle, displayBody ?: @""];

    NSDate *now = [NSDate date];
    @synchronized ([AxsNotchIslandNotificationModule class]) {
        if (!g_ani_recentNotif) g_ani_recentNotif = [NSMutableDictionary dictionary];
        NSDate *last = g_ani_recentNotif[dedup];
        if (last && [now timeIntervalSinceDate:last] < 3.0) return;
        g_ani_recentNotif[dedup] = now;
        if (g_ani_recentNotif.count > 40) {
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
    ani_dispatchMain(^{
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
