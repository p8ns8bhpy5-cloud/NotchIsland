#import "AxsNotchIslandConfig.h"
#import "AxsNotchIslandPreferences.h"

@interface AxsNotchIslandConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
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
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:AxsNotchIslandPreferencesChanged object:self];
    });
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
