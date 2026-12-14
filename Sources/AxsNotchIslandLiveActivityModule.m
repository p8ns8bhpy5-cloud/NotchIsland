#import "AxsNotchIslandLiveActivityModule.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandPrivate.h"
#import <dlfcn.h>

// 自建刘海胶囊里使用的系统活动宿主形态。
// 0=锁屏列表项(紧凑) 1=banner 2=StandBy 3=StandBy compact 7=全屏。
// 真机若尺寸/样式不理想，优先在 0/1 之间切换并观察日志。
static const long long kANIHostSceneType = 1;

@interface ANILiveEntry : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, strong) id descriptor;
@property (nonatomic, strong) id contentUpdate;
@property (nonatomic, strong) UIViewController *host;
@property (nonatomic, strong) NSDate *updatedAt;
@end
@implementation ANILiveEntry
@end

@interface AxsNotchIslandLiveActivityModule ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, ANILiveEntry *> *entries;
@property (nonatomic, strong) id center;
@property (nonatomic, strong) id descriptorToken;
@property (nonatomic, strong) id contentToken;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL nativeEnabled;
@end

@implementation AxsNotchIslandLiveActivityModule

+ (instancetype)sharedModule {
    static AxsNotchIslandLiveActivityModule *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = [[self alloc] init];
        m.moduleID = @"liveActivity";
        m.moduleTitle = @"实时活动";
        m.enabledKey = ANIKeyLiveActivities;
    });
    return m;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _entries = [NSMutableDictionary dictionary];
        _nativeEnabled = [AxsNotchIslandKeys boolForKey:ANIKeyLiveNativeRender];
    }
    return self;
}

#pragma mark - 生命周期

- (void)ani_start {
    if (self.started) return;
    if (![self ani_isEnabled]) {
        ANILog(@"live module disabled, skip start");
        return;
    }
    self.started = YES;
    [self loadPrivateFrameworks];

    Class centerCls = NSClassFromString(@"ACActivityCenter");
    if (!centerCls) {
        ANILogAlways(@"ACActivityCenter class unavailable (iOS < 16.1?)");
        return;
    }
    id center = [[centerCls alloc] init];
    if (!center) {
        ANILogAlways(@"ACActivityCenter init failed");
        return;
    }
    self.center = center;

    // 描述符全量列表（活动元数据）。
    if ([center respondsToSelector:@selector(observeDescriptorsWithHandler:)]) {
        __weak typeof(self) weakSelf = self;
        self.descriptorToken = ((id (*)(id, SEL, id))objc_msgSend)(
            center, @selector(observeDescriptorsWithHandler:),
            ^(NSArray *descriptors) {
                [weakSelf handleDescriptors:descriptors];
            });
    }

    // 内容更新（state==2 为 dismissed）。
    if ([center respondsToSelector:@selector(observeContentUpdatesWithHandler:)]) {
        __weak typeof(self) weakSelf = self;
        self.contentToken = ((id (*)(id, SEL, id))objc_msgSend)(
            center, @selector(observeContentUpdatesWithHandler:),
            ^(id update) {
                [weakSelf handleContentUpdate:update];
            });
    }

    ANILogAlways(@"live module started center=%@ descToken=%@ contentToken=%@",
                 centerCls, self.descriptorToken ? @"ok" : @"nil", self.contentToken ? @"ok" : @"nil");
}

- (void)ani_stop {
    self.started = NO;
    [self.entries removeAllObjects];
    [self clearAllCards];
    self.center = nil;
    self.descriptorToken = nil;
    self.contentToken = nil;
}

- (void)ani_configurationDidChange {
    BOOL nowNative = [AxsNotchIslandKeys boolForKey:ANIKeyLiveNativeRender];
    BOOL enabled = [AxsNotchIslandKeys boolForKey:ANIKeyLiveActivities];
    if (!enabled) {
        [self clearAllCards];
        return;
    }
    if (nowNative != self.nativeEnabled) {
        self.nativeEnabled = nowNative;
        if (!nowNative) {
            // 关闭原生渲染：销毁所有 host，卡片回退自绘。
            for (ANILiveEntry *e in self.entries.allValues) {
                [self destroyHostForEntry:e];
            }
        } else {
            // 开启：为现有活动补建 host。
            for (ANILiveEntry *e in self.entries.allValues) {
                if (e.descriptor && !e.host) [self createHostForEntry:e];
            }
        }
        [self publishCurrent];
    }
}

- (void)loadPrivateFrameworks {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *paths[] = {
            "/System/Library/Frameworks/ActivityKit.framework/ActivityKit",
            "/System/Library/PrivateFrameworks/ActivityUIServices.framework/ActivityUIServices",
        };
        for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
            void *h = dlopen(paths[i], RTLD_NOW | RTLD_LOCAL);
            ANILog(@"dlopen %s -> %p", paths[i], h);
        }
    });
}

#pragma mark - 数据回调（可能在后台队列，统一回主线程）

- (void)handleDescriptors:(NSArray *)descriptors {
    if (![descriptors isKindOfClass:[NSArray class]]) return;
    axs_notchisland_on_main(^{
        for (id descriptor in descriptors) {
            NSString *identifier = [self identifierFromDescriptor:descriptor];
            if (identifier.length == 0) continue;
            NSString *bundleID = [self bundleIDFromDescriptor:descriptor];
            if ([AxsNotchIslandLiveActivityModule isSystemMediaBundle:bundleID]) {
                // 系统音乐实时活动交给 MediaModule 音乐卡，避免占位卡抢占。
                if (self.entries[identifier]) {
                    [self destroyHostForEntry:self.entries[identifier]];
                    [self.entries removeObjectForKey:identifier];
                    [self clearCardIdentifier:identifier];
                }
                ANILog(@"skip system media live activity id=%@ bundle=%@", identifier, bundleID);
                continue;
            }
            ANILiveEntry *entry = self.entries[identifier];
            if (!entry) {
                entry = [[ANILiveEntry alloc] init];
                entry.identifier = identifier;
                self.entries[identifier] = entry;
            }
            entry.descriptor = descriptor;
            entry.bundleID = [self bundleIDFromDescriptor:descriptor];
            entry.appName = [AxsNotchIslandModuleBase ani_appNameForBundleID:entry.bundleID];
            entry.updatedAt = [NSDate date];
            if (self.nativeEnabled && !entry.host) [self createHostForEntry:entry];
        }
        ANILog(@"descriptors count=%lu entries=%lu", (unsigned long)descriptors.count, (unsigned long)self.entries.count);
        [self publishCurrent];
    });
}

- (void)handleContentUpdate:(id)update {
    if (!update) return;
    axs_notchisland_on_main(^{
        NSString *identifier = nil;
        long long state = 0;
        id descriptor = nil;
        @try {
            if ([update respondsToSelector:@selector(identifier)]) {
                identifier = ((NSString * (*)(id, SEL))objc_msgSend)(update, @selector(identifier));
            }
            if ([update respondsToSelector:@selector(state)]) {
                state = ((long long (*)(id, SEL))objc_msgSend)(update, @selector(state));
            }
            if ([update respondsToSelector:@selector(descriptor)]) {
                descriptor = ((id (*)(id, SEL))objc_msgSend)(update, @selector(descriptor));
            }
        } @catch (__unused NSException *e) {}

        if (identifier.length == 0 && descriptor) {
            identifier = [self identifierFromDescriptor:descriptor];
        }
        if (identifier.length == 0) return;

        // 系统媒体实时活动一律让位给音乐卡。
        NSString *bundleID = [self bundleIDFromDescriptor:descriptor];
        if ([AxsNotchIslandLiveActivityModule isSystemMediaBundle:bundleID]) {
            ANILiveEntry *existing = self.entries[identifier];
            if (existing) {
                [self destroyHostForEntry:existing];
                [self.entries removeObjectForKey:identifier];
                [self clearCardIdentifier:identifier];
                [self publishCurrent];
            }
            return;
        }

        // state==2：活动被 dismiss/结束。
        if (state == 2) {
            ANILiveEntry *entry = self.entries[identifier];
            if (entry) [self destroyHostForEntry:entry];
            [self.entries removeObjectForKey:identifier];
            [self clearCardIdentifier:identifier];
            ANILog(@"live activity ended id=%@", identifier);
            [self publishCurrent];
            return;
        }

        ANILiveEntry *entry = self.entries[identifier];
        if (!entry) {
            entry = [[ANILiveEntry alloc] init];
            entry.identifier = identifier;
            self.entries[identifier] = entry;
        }
        if (descriptor) entry.descriptor = descriptor;
        entry.contentUpdate = update;
        if (entry.descriptor) {
            entry.bundleID = [self bundleIDFromDescriptor:entry.descriptor];
            entry.appName = [AxsNotchIslandModuleBase ani_appNameForBundleID:entry.bundleID];
        }
        entry.updatedAt = [NSDate date];
        if (self.nativeEnabled && entry.descriptor && !entry.host) [self createHostForEntry:entry];
        [self publishCurrent];
    });
}

#pragma mark - 取值辅助

// 系统“正在播放”实时活动（MediaRemoteUI 等）与 MediaModule 的 MediaRemote 音乐卡是同一播放状态。
// 若让它走实时活动自绘，只会显示成“MediaRemoteUI / 实时活动”的粗糙占位；
// 因此这里直接排除，让位给带封面/进度/控制的音乐卡。
+ (BOOL)isSystemMediaBundle:(NSString *)bundleID {
    if (bundleID.length == 0) return NO;
    static NSArray<NSString *> *prefixes;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        prefixes = @[
            @"com.apple.MediaRemoteUI",
            @"com.apple.MediaRemote",
            @"com.apple.Music",
            @"com.apple.NowPlaying",
            @"com.apple.NowPlayingWidget",
            @"com.apple.avkit",
        ];
    });
    for (NSString *p in prefixes) {
        if ([bundleID isEqualToString:p] || [bundleID hasPrefix:[p stringByAppendingString:@"."]]) return YES;
    }
    return NO;
}

- (NSString *)identifierFromDescriptor:(id)descriptor {
    if (!descriptor || ![descriptor respondsToSelector:@selector(activityIdentifier)]) return nil;
    @try {
        return ((NSString * (*)(id, SEL))objc_msgSend)(descriptor, @selector(activityIdentifier));
    } @catch (__unused NSException *e) { return nil; }
}

- (NSString *)bundleIDFromDescriptor:(id)descriptor {
    if (!descriptor || ![descriptor respondsToSelector:@selector(platterTargetBundleIdentifier)]) return nil;
    @try {
        return ((NSString * (*)(id, SEL))objc_msgSend)(descriptor, @selector(platterTargetBundleIdentifier));
    } @catch (__unused NSException *e) { return nil; }
}

#pragma mark - 卡片发布（只展示最新一个，liveMaxActivities 预留多活动）

- (void)publishCurrent {
    if (![self ani_isEnabled]) {
        [self clearAllCards];
        return;
    }
    ANILiveEntry *current = nil;
    for (ANILiveEntry *e in self.entries.allValues) {
        if ([AxsNotchIslandLiveActivityModule isSystemMediaBundle:e.bundleID]) continue;
        if (!current || [e.updatedAt compare:current.updatedAt] == NSOrderedDescending) current = e;
    }
    if (!current) {
        [self clearAllCards];
        return;
    }

    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindLiveActivity
                                                      moduleID:[self ani_moduleIdentifier]
                                                   identifier:current.identifier];
    card.title = current.appName.length ? current.appName : @"实时活动";
    card.subtitle = @"实时活动";
    card.detail = current.bundleID;
    card.iconBundleID = current.bundleID;
    card.persistent = YES;
    card.priority = 95;
    card.actionBundleID = current.bundleID;
    card.wantsExpanded = NO;
    card.nativeHost = self.nativeEnabled ? current.host : nil;
    card.userInfo = @{@"activityID": current.identifier ?: @""};
    [self publishCard:card];
}

#pragma mark - 原生 host 渲染（ACUISActivityHostViewControllerFactory）

- (void)createHostForEntry:(ANILiveEntry *)entry {
    if (!entry.descriptor || entry.host) return;
    Class factoryCls = NSClassFromString(@"ACUISActivityHostViewControllerFactory");
    Class itemMetricsCls = NSClassFromString(@"ACUISActivityItemMetricsRequest");
    Class metricsCls = NSClassFromString(@"ACUISActivityMetricsRequest");
    Class sizeCls = NSClassFromString(@"ACUISSizeDimensionRequest");
    if (!factoryCls || !itemMetricsCls || !metricsCls || !sizeCls) {
        ANILogAlways(@"ACUIS classes missing factory=%d item=%d metrics=%d size=%d",
                     factoryCls != Nil, itemMetricsCls != Nil, metricsCls != Nil, sizeCls != Nil);
        return;
    }

    @try {
        // 宽度固定 340。
        id widthReq = nil;
        if ([sizeCls respondsToSelector:@selector(fixed:)]) {
            widthReq = ((id (*)(id, SEL, CGFloat))objc_msgSend)(sizeCls, @selector(fixed:), 340.0);
        }
        // 高度：iOS17.0 上 initWithMinimum:maximum: 可能不存在（真机报 unrecognized selector），
        // 依次尝试：min/max 自适应 → fixed: 固定 96 → 直接用数值（部分版本 init 接受 CGFloat）。
        id heightReq = nil;
        if ([sizeCls instancesRespondToSelector:@selector(initWithMinimum:maximum:)]) {
            heightReq = ((id (*)(id, SEL, CGFloat, CGFloat))objc_msgSend)(
                [sizeCls alloc], @selector(initWithMinimum:maximum:), 44.0, 120.0);
        }
        if (!heightReq && [sizeCls respondsToSelector:@selector(fixed:)]) {
            heightReq = ((id (*)(id, SEL, CGFloat))objc_msgSend)(sizeCls, @selector(fixed:), 96.0);
        }
        if (!widthReq || !heightReq) {
            ANILogAlways(@"size request creation failed width=%d height=%d (fixed=%d minmax=%d)",
                         widthReq != nil, heightReq != nil,
                         [sizeCls respondsToSelector:@selector(fixed:)],
                         [sizeCls instancesRespondToSelector:@selector(initWithMinimum:maximum:)]);
            return;
        }
        id itemMetrics = nil;
        if ([itemMetricsCls instancesRespondToSelector:@selector(initWithWidth:height:cornerRadius:)]) {
            itemMetrics = ((id (*)(id, SEL, id, id, CGFloat))objc_msgSend)(
                [itemMetricsCls alloc], @selector(initWithWidth:height:cornerRadius:),
                widthReq, heightReq, 22.0);
        }
        id metrics = nil;
        if ([metricsCls instancesRespondToSelector:@selector(initWithLockScreenMetrics:)]) {
            metrics = ((id (*)(id, SEL, id))objc_msgSend)(
                [metricsCls alloc], @selector(initWithLockScreenMetrics:), itemMetrics);
        }
        if (!itemMetrics || !metrics) {
            ANILogAlways(@"metrics creation failed item=%d metrics=%d", itemMetrics != nil, metrics != nil);
            return;
        }

        id host = ((id (*)(id, SEL, id, long long, id))objc_msgSend)(
            factoryCls,
            @selector(activityHostViewControllerWithDescriptor:sceneType:metricsRequest:),
            entry.descriptor, kANIHostSceneType, metrics);
        if (!host) {
            ANILogAlways(@"factory returned nil host");
            return;
        }

        if ([host respondsToSelector:@selector(setPresentationMode:)]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(host, @selector(setPresentationMode:), 1);
        }
        if ([host respondsToSelector:@selector(setVisibility:)]) {
            ((void (*)(id, SEL, NSInteger))objc_msgSend)(host, @selector(setVisibility:), 2);
        }
        if ([host respondsToSelector:@selector(setShouldShareTouchesWithHost:)]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(host, @selector(setShouldShareTouchesWithHost:), YES);
        }
        if ([host respondsToSelector:@selector(setDelegate:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(host, @selector(setDelegate:), self);
        }
        if ([host respondsToSelector:@selector(ensureContent:queue:completion:)]) {
            ((void (*)(id, SEL, NSTimeInterval, dispatch_queue_t, id))objc_msgSend)(
                host, @selector(ensureContent:queue:completion:),
                20.0, dispatch_get_main_queue(),
                ^(NSError *error) {
                    ANILog(@"ensureContent id=%@ error=%@", entry.identifier, error);
                });
        }
        entry.host = host;
        ANILogAlways(@"native host created id=%@ scene=%lld", entry.identifier, kANIHostSceneType);
    } @catch (NSException *e) {
        ANILogAlways(@"createHost exception: %@", e);
    }
}

- (void)destroyHostForEntry:(ANILiveEntry *)entry {
    UIViewController *host = entry.host;
    if (!host) return;
    @try {
        if ([host respondsToSelector:@selector(invalidate)]) {
            ((void (*)(id, SEL))objc_msgSend)(host, @selector(invalidate));
        }
        [host willMoveToParentViewController:nil];
        [host.view removeFromSuperview];
        [host removeFromParentViewController];
    } @catch (__unused NSException *e) {}
    entry.host = nil;
}

#pragma mark - 点按：打开来源 App（原生 host delegate 与自绘卡片共用）

- (void)ani_handleCardTap:(AxsNotchIslandCard *)card {
    NSString *bundleID = card.actionBundleID;
    if (bundleID.length == 0) {
        ANILiveEntry *current = nil;
        for (ANILiveEntry *e in self.entries.allValues) {
            if (!current || [e.updatedAt compare:current.updatedAt] == NSOrderedDescending) current = e;
        }
        bundleID = current.bundleID;
    }
    [AxsNotchIslandModuleBase ani_openBundleID:bundleID];
}

// ACUISActivityHostViewControllerDelegate：点按活动内容请求跳转。
- (void)activityHostViewController:(id)host requestsLaunchWithAction:(id)action {
    ANILog(@"native host requestsLaunch action=%@", action);
    [self ani_handleCardTap:nil];
}

@end
