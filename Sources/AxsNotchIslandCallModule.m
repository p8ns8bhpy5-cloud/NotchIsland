#import "AxsNotchIslandCallModule.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandCommon.h"
#import <dlfcn.h>

static id ani_callProp(id call, NSString *selName) {
    if (!call || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![call respondsToSelector:sel]) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(call, sel); }
    @catch (__unused NSException *e) { return nil; }
}

static BOOL ani_callBool(id call, NSString *selName) {
    id v = ani_callProp(call, selName);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

// 读取私有框架的 NSString 常量（失败回退字面量）。
static NSString *ani_tuConstant(NSString *symbol, NSString *fallback) {
    void *sym = dlsym(RTLD_DEFAULT, symbol.UTF8String);
    if (sym) {
        CFStringRef ref = *(CFStringRef *)sym;
        if (ref) return (__bridge NSString *)ref;
    }
    return fallback;
}

@interface AxsNotchIslandCallModule ()
@property (nonatomic, strong) NSTimer *durationTimer;
@property (nonatomic, strong) NSDate *connectedSince;
@property (nonatomic, copy) NSString *activeCallID;
@end

@implementation AxsNotchIslandCallModule

+ (instancetype)sharedModule {
    static AxsNotchIslandCallModule *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = [[self alloc] init];
        m.moduleID = @"call";
        m.moduleTitle = @"通话";
        m.enabledKey = ANIKeyCalls;
    });
    return m;
}

- (void)ani_start {
    if (![self ani_isEnabled]) return;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    NSArray<NSString *> *names = @[
        ani_tuConstant(@"TUCallCenterCallStatusChangedNotification", @"TUCallCenterCallStatusChangedNotification"),
        ani_tuConstant(@"TUCallCenterCallConnectedNotification", @"TUCallCenterCallConnectedNotification"),
        ani_tuConstant(@"TUCallCenterCallDisconnectedNotification", @"TUCallCenterCallDisconnectedNotification"),
        ani_tuConstant(@"TUCallCenterCallDisplayContextChangedNotification", @"TUCallCenterCallDisplayContextChangedNotification"),
        ani_tuConstant(@"TUCallCenterCallIsSendingAudioChangedNotification", @"TUCallCenterCallIsSendingAudioChangedNotification"),
        ani_tuConstant(@"TUCallCenterCallUplinkMutedChangedNotification", @"TUCallCenterCallUplinkMutedChangedNotification"),
    ];
    for (NSString *name in names) {
        [nc addObserver:self selector:@selector(callDidChange:) name:name object:nil];
    }
    [self refresh];
    ANILogAlways(@"call module started");
}

- (void)ani_stop {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.durationTimer invalidate];
    [self clearAllCards];
}

- (void)ani_configurationDidChange {
    if (![self ani_isEnabled]) [self clearAllCards];
    else [self refresh];
}

- (void)callDidChange:(NSNotification *)note {
    [self refresh];
}

- (id)currentCallCenter {
    Class cls = NSClassFromString(@"TUCallCenter");
    if (!cls) return nil;
    if (![cls respondsToSelector:@selector(sharedInstance)]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, @selector(sharedInstance));
}

- (NSArray *)currentCalls {
    id center = [self currentCallCenter];
    if (!center) return nil;
    id calls = ani_callProp(center, @"currentCalls");
    return [calls isKindOfClass:[NSArray class]] ? calls : nil;
}

- (void)refresh {
    if (![self ani_isEnabled]) { [self clearAllCards]; return; }
    NSArray *calls = [self currentCalls];
    id call = calls.firstObject;
    if (!call) {
        [self stopDurationTimer];
        self.connectedSince = nil;
        self.activeCallID = nil;
        [self clearAllCards];
        return;
    }

    NSString *callID = ani_callProp(call, @"callIdentifier") ?: ani_callProp(call, @"uniqueIdentifier");
    NSString *name = ani_callProp(call, @"displayName");
    NSString *handle = ani_callProp(call, @"handle") ?: ani_callProp(call, @"destinationID");
    if (![name isKindOfClass:[NSString class]] || name.length == 0) {
        name = [handle isKindOfClass:[NSString class]] ? handle : @"未知号码";
    }
    BOOL connected = ani_callBool(call, @"isConnected");
    BOOL outgoing = ani_callBool(call, @"isOutgoing");
    BOOL onHold = ani_callBool(call, @"isOnHold");
    BOOL muted = ani_callBool(call, @"isMuted") || ani_callBool(call, @"isUplinkMuted");

    // 通话时长计时。
    if (connected) {
        if (![self.activeCallID isEqualToString:callID]) {
            self.activeCallID = callID;
            self.connectedSince = [NSDate date];
            [self startDurationTimer];
        }
    } else {
        [self stopDurationTimer];
        self.connectedSince = nil;
    }

    NSString *status;
    if (onHold) status = @"已保持";
    else if (connected) status = muted ? @"通话中 · 已静音" : @"通话中";
    else if (outgoing) status = @"正在呼叫…";
    else status = @"来电";

    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindCall
                                                      moduleID:[self ani_moduleIdentifier]
                                                   identifier:callID.length ? callID : @"activeCall"];
    card.title = name;
    card.subtitle = status;
    card.detail = [handle isKindOfClass:[NSString class]] ? handle : nil;
    card.iconBundleID = @"com.apple.mobilephone";
    card.persistent = YES;
    card.priority = 100;
    card.actionBundleID = @"com.apple.mobilephone";
    card.wantsExpanded = (!connected && !outgoing && [AxsNotchIslandKeys boolForKey:ANIKeyExpandIncomingCalls]);
    card.progressText = connected ? [self durationText] : nil;
    [self publishCard:card];
}

- (NSString *)durationText {
    if (!self.connectedSince) return nil;
    NSTimeInterval t = -[self.connectedSince timeIntervalSinceNow];
    NSInteger s = (NSInteger)t;
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(s / 60), (long)(s % 60)];
}

- (void)startDurationTimer {
    [self.durationTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.durationTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        // 仅刷新当前卡片的时长文本（重新 publish 同 id 卡片）。
        [self refresh];
    }];
}

- (void)stopDurationTimer {
    [self.durationTimer invalidate];
    self.durationTimer = nil;
}

- (void)ani_handleCardTap:(AxsNotchIslandCard *)card {
    [AxsNotchIslandModuleBase ani_openBundleID:@"com.apple.mobilephone"];
}

@end
