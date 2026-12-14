#import "AxsNotchIslandController.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandConfig.h"
#import "AxsNotchIslandPreferences.h"
#import "AxsNotchIslandBus.h"
#import "AxsNotchIslandWindow.h"
#import "AxsNotchIslandIslandView.h"
#import "AxsNotchIslandLiveActivityModule.h"
#import "AxsNotchIslandMediaModule.h"
#import "AxsNotchIslandCallModule.h"
#import "AxsNotchIslandEventModules.h"

// 面板“显示测试卡片”按钮 post 的 Darwin 通知（与 Prefs 侧常量一致）。
static NSString *const kANITestCardNotification = @"com.axs.notchisland.testCard";

@interface AxsNotchIslandController () <AxsNotchIslandBusDelegate>
@property (nonatomic, strong) AxsNotchIslandWindow *window;
@property (nonatomic, strong) NSArray<id<AxsNotchIslandModule>> *modules;
@property (nonatomic, assign) BOOL assembled;
@property (nonatomic, assign) BOOL running;
- (void)showTestCard;
@end

@implementation AxsNotchIslandController

static void axs_notchisland_testCardDarwinTrampoline(CFNotificationCenterRef center, void *observer,
                                                      CFStringRef name, const void *object, CFDictionaryRef info) {
    AxsNotchIslandController *controller = (__bridge AxsNotchIslandController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try { [controller showTestCard]; }
        @catch (NSException *e) { ANILogAlways(@"showTestCard exception: %@", e); }
    });
}

+ (instancetype)sharedController {
    static AxsNotchIslandController *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

+ (void)axs_notchisland_install {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @autoreleasepool {
            if (!axs_notchisland_isSpringBoardProc()) {
                ANILogAlways(@"not SpringBoard, skip install");
                return;
            }
            // 先初始化配置快照（读文件 + 注册 Darwin）。
            @try { [AxsNotchIslandConfig axs_notchisland_shared]; }
            @catch (__unused NSException *e) {}

            axs_notchisland_debugLogEnabled = [AxsNotchIslandKeys boolForKey:ANIKeyDebugLog];
            ANILogAlways(@"install begin (debug=%d)", axs_notchisland_debugLogEnabled);

            // UIWindow / 模块装配必须在主线程。
            dispatch_async(dispatch_get_main_queue(), ^{
                @try { [[self sharedController] assemble]; }
                @catch (NSException *e) { ANILogAlways(@"assemble exception: %@", e); }
            });
        }
    });
}

- (void)assemble {
    if (self.assembled) return;
    self.assembled = YES;

    // 1) 窗口
    UIWindowScene *scene = [AxsNotchIslandWindow ani_activeWindowScene];
    self.window = [[AxsNotchIslandWindow alloc] initWithWindowScene:scene];
    self.window.rootController.islandView.hostParentViewController = self.window.rootController;

    // 2) 总线 delegate
    [AxsNotchIslandBus sharedBus].delegate = self;

    // 3) 模块（实时活动 / 音乐 / 通话 / 其余事件模块）
    NSMutableArray *modules = [NSMutableArray array];
    [modules addObject:[AxsNotchIslandLiveActivityModule sharedModule]];
    [modules addObject:[AxsNotchIslandMediaModule sharedModule]];
    [modules addObject:[AxsNotchIslandCallModule sharedModule]];
    [modules addObjectsFromArray:[AxsNotchIslandEventModules allModules]];
    self.modules = modules;
    for (id<AxsNotchIslandModule> m in modules) {
        [[AxsNotchIslandBus sharedBus] ani_registerModule:m];
    }

    // 4) 配置变更（Config 已在主线程 post 本地通知）
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(preferencesChanged:)
                                                 name:AxsNotchIslandPreferencesChanged
                                               object:nil];

    // 4.1) 面板“显示测试卡片”：Darwin 通知 → 主线程弹一张瞬时卡（不依赖真实事件）。
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    axs_notchisland_testCardDarwinTrampoline,
                                    (__bridge CFStringRef)kANITestCardNotification,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    // 5) 按当前开关启动
    [self applyEnabledState];
    ANILogAlways(@"assemble done, modules=%lu", (unsigned long)modules.count);
}

- (void)preferencesChanged:(NSNotification *)note {
    axs_notchisland_debugLogEnabled = [AxsNotchIslandKeys boolForKey:ANIKeyDebugLog];
    [self applyEnabledState];
    [[AxsNotchIslandBus sharedBus] ani_notifyConfigurationChanged];
    [self.window ani_reloadPreferences];
}

- (void)applyEnabledState {
    BOOL enabled = [AxsNotchIslandKeys boolForKey:ANIKeyEnabled];
    ANILogAlways(@"applyEnabledState enabled=%d running=%d", enabled, self.running);
    if (enabled && !self.running) {
        self.running = YES;
        [self.window ani_install];
        for (id<AxsNotchIslandModule> m in self.modules) {
            @try {
                if ([m ani_isEnabled]) [m ani_start];
                else ANILogAlways(@"module %@ disabled by config", [m ani_moduleIdentifier]);
            } @catch (NSException *e) { ANILogAlways(@"start %@ failed: %@", [m ani_moduleIdentifier], e); }
        }
        ANILogAlways(@"running started：刘海窗口与模块已启动");
    } else if (!enabled && self.running) {
        self.running = NO;
        for (id<AxsNotchIslandModule> m in self.modules) {
            @try { [m ani_stop]; } @catch (__unused NSException *e) {}
        }
        self.window.hidden = YES;
        ANILogAlways(@"running stopped");
    } else if (!enabled) {
        // 首次装配且总开关关闭：明确提示，避免“装了没反应”误判为加载失败。
        ANILogAlways(@"总开关 enabled=NO：刘海不显示。请在 设置→刘海灵动岛 打开“启用刘海灵动岛”并注销 SpringBoard。");
    }
}

#pragma mark - 面板测试卡片（自验证刘海窗口/渲染/位置）

- (void)showTestCard {
    // 若总开关未开，先把窗口装起来，保证测试卡可见；不回写用户偏好。
    if (!self.running) {
        ANILogAlways(@"测试卡片：检测到总开关未开启，临时装配窗口用于预览（不修改设置）");
        self.running = YES;
        [self.window ani_install];
    }
    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindAlert
                                                      moduleID:@"__test__"
                                                   identifier:@"test-card"];
    card.title = @"刘海灵动岛 · 测试";
    card.subtitle = @"如果你能看到这张胶囊，说明插件已成功加载并显示";
    card.detail = @"点按可展开 / 收起，4 秒后自动消失";
    card.persistent = NO;
    card.transientDuration = 4.0;
    card.priority = 999;
    card.wantsExpanded = NO;
    card.timestamp = [NSDate date];
    [[AxsNotchIslandBus sharedBus] ani_presentTransientCard:card duration:4.0];
    ANILogAlways(@"测试卡片已推送（window hidden=%d, keyWindow=%@）",
                 self.window.hidden, NSStringFromClass([self.window class]));
}

#pragma mark - BusDelegate（主线程回调）

- (void)ani_busDidUpdateActiveCard:(AxsNotchIslandCard *)card {
    [self.window.rootController.islandView ani_updateWithCard:card];
}

- (void)ani_busDidRequestExpand:(BOOL)expand {
    [self.window.rootController.islandView ani_setState:expand ? ANIIslandStateExpanded : ANIIslandStateCompact
                                              animated:YES];
}

@end
