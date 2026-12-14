#import "AxsNotchIslandConfig.h"
#import "AxsNotchIslandPreferences.h"
#import "AxsNotchIslandPaths.h"
#import "AxsNotchIslandCommon.h"

@interface AxsNotchIslandConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
@property (nonatomic, assign) BOOL didLogInitialSnapshot;
@end

static void axs_notchisland_preferencesDidChange(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef info) {
    AxsNotchIslandConfig *config = (__bridge AxsNotchIslandConfig *)observer;
    dispatch_async(config.reloadQueue, ^{
        [config axs_notchisland_reload];
    });
}

@implementation AxsNotchIslandConfig

+ (instancetype)axs_notchisland_shared {
    static AxsNotchIslandConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _reloadQueue = dispatch_queue_create("com.axs.notchisland.preferences", DISPATCH_QUEUE_SERIAL);
        [self axs_notchisland_reload];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axs_notchisland_preferencesDidChange,
            (__bridge CFStringRef)AxsNotchIslandPreferencesChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        // Close the window between the first read and observer registration.
        dispatch_async(_reloadQueue, ^{ [self axs_notchisland_reload]; });
    }
    return self;
}

- (void)axs_notchisland_reload {
    self.snapshot = axs_notchisland_readPreferences();
    // 仅在进程首次加载时打印一次完整偏好现场，用于定位“面板改了、respring 后又丢值”。
    if (!self.didLogInitialSnapshot) {
        self.didLogInitialSnapshot = YES;
        [self axs_notchisland_logInitialSnapshot];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:AxsNotchIslandPreferencesChanged object:self];
    });
}

- (void)axs_notchisland_logInitialSnapshot {
    @try {
        NSString *path = axs_notchisland_preferencesPath();
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL exists = [fm fileExistsAtPath:path];
        NSDictionary *attrs = exists ? [fm attributesOfItemAtPath:path error:nil] : nil;
        NSDate *mtime = attrs[NSFileModificationDate];
        NSDictionary *snap = self.snapshot ?: @{};
        // 关键开关原始值（不经过 Defaults 兜底），便于判断磁盘上到底存了什么。
        NSArray<NSString *> *keys = @[@"enabled", @"media", @"expClipboard",
                                      @"expNotifNotch", @"expAlertNotch",
                                      @"pausedMedia", @"mediaTitle"];
        NSMutableString *raw = [NSMutableString string];
        for (NSString *k in keys) {
            id v = snap[k];
            [raw appendFormat:@"%@=%@ ", k, v ?: @"<nil>"];
        }
        // 同时对比 NSUserDefaults 域，判断是否存在 cfprefsd 与磁盘不一致。
        NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:AxsNotchIslandPreferencesDomain];
        NSDictionary *udDomain = [ud persistentDomainForName:AxsNotchIslandPreferencesDomain] ?: @{};
        NSMutableString *udRaw = [NSMutableString string];
        for (NSString *k in keys) {
            [udRaw appendFormat:@"%@=%@ ", k, udDomain[k] ?: @"<nil>"];
        }
        ANILogAlways(@"config initial path=%@ exists=%d mtime=%@", path, exists, mtime ?: @"-");
        ANILogAlways(@"config initial file-snapshot: %@", raw);
        ANILogAlways(@"config initial nsdefaults-domain: %@", udRaw);
        ANILogAlways(@"config initial snapshot count=%lu", (unsigned long)snap.count);
    } @catch (NSException *e) {
        ANILogAlways(@"config initial snapshot log exception: %@ reason=%@",
                     NSStringFromClass([e class]), e.reason);
    }
}

- (id)axs_notchisland_valueForKey:(NSString *)key defaultValue:(id)defaultValue {
    return self.snapshot[key] ?: defaultValue;
}

- (BOOL)axs_notchisland_isEnabled {
    id value = [self axs_notchisland_valueForKey:@"enabled" defaultValue:@(NO)];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : NO;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

@end
