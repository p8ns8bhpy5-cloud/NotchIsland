#import "AxsNotchIslandBus.h"
#import "AxsNotchIslandCommon.h"

@implementation AxsNotchIslandCard

+ (instancetype)cardWithKind:(ANICardKind)kind moduleID:(NSString *)moduleID identifier:(NSString *)identifier {
    AxsNotchIslandCard *card = [[AxsNotchIslandCard alloc] init];
    card.kind = kind;
    card.moduleID = moduleID;
    card.identifier = identifier ?: [NSUUID UUID].UUIDString;
    card.progress = NAN;
    card.priority = 0;
    card.persistent = YES;
    card.transientDuration = 3.0;
    card.timestamp = [NSDate date];
    return card;
}

@end

@interface AxsNotchIslandBus ()
@property (nonatomic, strong) NSMutableArray<id<AxsNotchIslandModule>> *modules;
@property (nonatomic, strong) NSMutableDictionary<NSString *, AxsNotchIslandCard *> *persistent; // key=moduleID|id
@property (nonatomic, strong) NSMutableArray<AxsNotchIslandCard *> *transient;
@property (nonatomic, strong) AxsNotchIslandCard *activeCard;
@property (nonatomic, strong) NSTimer *transientTimer;
@end

@implementation AxsNotchIslandBus

+ (instancetype)sharedBus {
    static AxsNotchIslandBus *bus;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ bus = [[self alloc] init]; });
    return bus;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _modules = [NSMutableArray array];
        _persistent = [NSMutableDictionary dictionary];
        _transient = [NSMutableArray array];
    }
    return self;
}

- (void)ani_registerModule:(id<AxsNotchIslandModule>)module {
    if (!module) return;
    @synchronized (self.modules) {
        if (![self.modules containsObject:module]) [self.modules addObject:module];
    }
    ANILog(@"register module %@", [module ani_moduleIdentifier]);
}

- (NSArray<id<AxsNotchIslandModule>> *)ani_modules {
    @synchronized (self.modules) { return [self.modules copy]; }
}

- (NSString *)keyForCard:(AxsNotchIslandCard *)card {
    return [NSString stringWithFormat:@"%@|%@", card.moduleID, card.identifier];
}

- (void)ani_publishCard:(AxsNotchIslandCard *)card {
    if (!card) return;
    card.timestamp = [NSDate date];
    axs_notchisland_on_main(^{
        if (card.persistent) {
            self.persistent[[self keyForCard:card]] = card;
        } else {
            // 瞬时卡：去重后插到最前，安排自动消失。
            [self.transient filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AxsNotchIslandCard *evaluated, NSDictionary *bindings) {
                return ![[self keyForCard:evaluated] isEqualToString:[self keyForCard:card]];
            }]];
            [self.transient insertObject:card atIndex:0];
            [self scheduleTransientExpiry];
        }
        ANILog(@"bus publish module=%@ kind=%ld persistent=%d key=%@ title=%@",
               card.moduleID, (long)card.kind, card.persistent, [self keyForCard:card], card.title);
        [self recomputeActive];
    });
}

- (void)ani_presentTransientCard:(AxsNotchIslandCard *)card duration:(NSTimeInterval)duration {
    card.persistent = NO;
    if (duration > 0) card.transientDuration = duration;
    [self ani_publishCard:card];
}

- (void)ani_clearCardForModule:(NSString *)moduleID identifier:(NSString *)identifier {
    axs_notchisland_on_main(^{
        if (identifier.length) {
            [self.persistent removeObjectForKey:[NSString stringWithFormat:@"%@|%@", moduleID, identifier]];
        } else {
            NSMutableArray *keys = [NSMutableArray array];
            for (NSString *key in self.persistent.allKeys) {
                if ([key hasPrefix:[NSString stringWithFormat:@"%@|", moduleID]]) [keys addObject:key];
            }
            [self.persistent removeObjectsForKeys:keys];
        }
        [self.transient filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(AxsNotchIslandCard *c, NSDictionary *b) {
            return ![c.moduleID isEqualToString:moduleID] || (identifier.length && ![c.identifier isEqualToString:identifier]);
        }]];
        [self recomputeActive];
    });
}

- (void)ani_clearAllForModule:(NSString *)moduleID {
    [self ani_clearCardForModule:moduleID identifier:nil];
}

- (void)scheduleTransientExpiry {
    [self.transientTimer invalidate];
    if (self.transient.count == 0) return;
    AxsNotchIslandCard *top = self.transient.firstObject;
    NSTimeInterval delay = top.transientDuration > 0 ? top.transientDuration : 3.0;
    __weak typeof(self) weakSelf = self;
    self.transientTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *t) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        if (self.transient.count) [self.transient removeObjectAtIndex:0];
        [self recomputeActive];
        [self scheduleTransientExpiry];
    }];
}

// 选择当前展示卡：瞬时卡优先（最新），否则持久卡按 priority、时间排序取第一。
- (void)recomputeActive {
    AxsNotchIslandCard *next = nil;
    if (self.transient.count) {
        next = self.transient.firstObject;
    } else if (self.persistent.count) {
        NSArray *all = self.persistent.allValues;
        next = [all sortedArrayUsingComparator:^NSComparisonResult(AxsNotchIslandCard *a, AxsNotchIslandCard *b) {
            if (a.priority != b.priority) return a.priority > b.priority ? NSOrderedAscending : NSOrderedDescending;
            return [b.timestamp compare:a.timestamp];
        }].firstObject;
    }
    BOOL changed = (next != self.activeCard) ||
                   (next && self.activeCard && ![next.identifier isEqualToString:self.activeCard.identifier]);
    self.activeCard = next;
    if (changed || next) {
        [self.delegate ani_busDidUpdateActiveCard:next];
    }
}

- (NSArray<AxsNotchIslandCard *> *)persistentCards {
    return self.persistent.allValues;
}

- (void)ani_notifyConfigurationChanged {
    for (id<AxsNotchIslandModule> module in [self ani_modules]) {
        if ([module respondsToSelector:@selector(ani_configurationDidChange)]) {
            @try {
                [module ani_configurationDidChange];
            } @catch (NSException *e) {
                // 不能静默吞掉：否则某个模块热切换/启动抛异常时，日志里只剩“enabled=1”，
                // 完全看不到失败原因。
                NSString *mid = [module respondsToSelector:@selector(ani_moduleIdentifier)]
                    ? [module ani_moduleIdentifier] : @"?";
                ANILogAlways(@"module %@ config exception: %@ reason=%@",
                             mid, NSStringFromClass([e class]), e.reason);
            }
        }
    }
    [self recomputeActive];
}

- (void)ani_handleTapOnActiveCard {
    AxsNotchIslandCard *card = self.activeCard;
    if (!card) return;
    for (id<AxsNotchIslandModule> module in [self ani_modules]) {
        if ([module ani_moduleIdentifier] && [card.moduleID isEqualToString:[module ani_moduleIdentifier]]) {
            if ([module respondsToSelector:@selector(ani_handleCardTap:)]) {
                @try { [module ani_handleCardTap:card]; } @catch (__unused NSException *e) {}
            }
            return;
        }
    }
}

- (void)ani_handleMediaCommand:(ANIMediaCommand)command {
    AxsNotchIslandCard *card = self.activeCard;
    if (!card) return;
    for (id<AxsNotchIslandModule> module in [self ani_modules]) {
        if ([module ani_moduleIdentifier] && [card.moduleID isEqualToString:[module ani_moduleIdentifier]]) {
            if ([module respondsToSelector:@selector(ani_handleMediaCommand:card:)]) {
                @try { [module ani_handleMediaCommand:command card:card]; }
                @catch (NSException *e) { ANILogAlways(@"media command %ld exception: %@", (long)command, e); }
            }
            return;
        }
    }
}

@end
