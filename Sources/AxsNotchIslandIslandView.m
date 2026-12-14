#import "AxsNotchIslandIslandView.h"
#import "AxsNotchIslandCardView.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandBus.h"

@interface AxsNotchIslandIslandView () <UIGestureRecognizerDelegate>

@property (nonatomic, strong) UIView *capsuleView;
@property (nonatomic, strong) AxsNotchIslandCardView *cardView;
@property (nonatomic, strong) UIView *nativeContainer;
@property (nonatomic, weak) UIViewController *currentHost;

@property (nonatomic, assign) ANIIslandState state;
@property (nonatomic, strong) AxsNotchIslandCard *card;
@property (nonatomic, copy) NSString *lastCardIdentifier;
@property (nonatomic, strong) NSTimer *collapseTimer;

// 配置缓存
@property (nonatomic, assign) CGFloat notchWOffset;
@property (nonatomic, assign) CGFloat notchHOffset;
@property (nonatomic, assign) CGFloat notchRoundness;
@property (nonatomic, assign) CGFloat sideMargin;
@property (nonatomic, assign) CGFloat roundness;
@property (nonatomic, assign) CGFloat bounciness;
@property (nonatomic, assign) CGFloat speed;
@property (nonatomic, assign) BOOL haptics;
@property (nonatomic, assign) BOOL notchPeek;
@property (nonatomic, assign) BOOL holdGesture;
@property (nonatomic, assign) BOOL swipeUpDismiss;
@property (nonatomic, assign) BOOL liveNativeRender;
@property (nonatomic, assign) BOOL virtualNotch;
@property (nonatomic, assign) BOOL virtualNotchIdle;
@property (nonatomic, assign) NSTimeInterval autoCollapseDelay;
@property (nonatomic, assign) NSTimeInterval lastHitLogTime;

@end

@implementation AxsNotchIslandIslandView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = YES;
        _state = ANIIslandStateIdle;

        _capsuleView = [[UIView alloc] init];
        _capsuleView.backgroundColor = axs_notchisland_blackCapsule();
        _capsuleView.clipsToBounds = YES;
        _capsuleView.userInteractionEnabled = YES;
        [self addSubview:_capsuleView];

        _cardView = [[AxsNotchIslandCardView alloc] init];
        _cardView.userInteractionEnabled = NO;
        [_capsuleView addSubview:_cardView];

        _nativeContainer = [[UIView alloc] init];
        _nativeContainer.backgroundColor = [UIColor clearColor];
        _nativeContainer.clipsToBounds = YES;
        _nativeContainer.hidden = YES;
        [_capsuleView addSubview:_nativeContainer];

        [self installGestures];
        [self ani_reloadPreferences];
    }
    return self;
}

#pragma mark - 配置

- (void)ani_reloadPreferences {
    self.notchWOffset = [AxsNotchIslandKeys doubleForKey:ANIKeyNotchWidthOffset];
    self.notchHOffset = [AxsNotchIslandKeys doubleForKey:ANIKeyNotchHeightOffset];
    self.notchRoundness = [AxsNotchIslandKeys doubleForKey:ANIKeyNotchRoundness];
    self.sideMargin = [AxsNotchIslandKeys doubleForKey:ANIKeyExpandedMargin];
    self.roundness = [AxsNotchIslandKeys doubleForKey:ANIKeyRoundness];
    self.bounciness = [AxsNotchIslandKeys doubleForKey:ANIKeyBounciness];
    self.speed = MAX(0.1, [AxsNotchIslandKeys doubleForKey:ANIKeyAnimationSpeed]);
    self.haptics = [AxsNotchIslandKeys boolForKey:ANIKeyHaptics];
    self.notchPeek = [AxsNotchIslandKeys boolForKey:ANIKeyNotchPeek];
    self.holdGesture = [AxsNotchIslandKeys boolForKey:ANIKeyHoldGesture];
    self.swipeUpDismiss = [AxsNotchIslandKeys boolForKey:ANIKeySwipeUpDismiss];
    self.liveNativeRender = [AxsNotchIslandKeys boolForKey:ANIKeyLiveNativeRender];
    self.virtualNotch = [AxsNotchIslandKeys boolForKey:ANIKeyVirtualNotch];
    self.virtualNotchIdle = [AxsNotchIslandKeys boolForKey:ANIKeyVirtualNotchIdle];
    self.autoCollapseDelay = MAX(0.5, [AxsNotchIslandKeys doubleForKey:ANIKeyAutoCollapseDelay]);

    [self setNeedsLayout];
    [self layoutIfNeeded];
}

#pragma mark - 几何

- (CGRect)frameForState:(ANIIslandState)state {
    CGRect b = self.bounds;
    CGRect notch = axs_notchisland_notchRect(self.notchWOffset, self.notchHOffset);
    CGFloat margin = MAX(4, self.sideMargin);
    switch (state) {
        case ANIIslandStateIdle:
            return notch;
        case ANIIslandStateCompact: {
            // 紧凑胶囊：宽度不占满整屏，左右至少各留 44pt 滑动/点击热区，
            // 避免顶部整条横带吞掉 SpringBoard 桌面左右翻页手势（剪贴板等高频卡
            // 常驻 Compact 时尤其明显）。宽度取“内容期望宽”与“屏宽-2*44”的较小值。
            CGFloat h = axs_notchisland_compactHeight();
            CGFloat y = CGRectGetMaxY(notch) - 14.0;
            CGFloat maxW = b.size.width - 88.0; // 左右各留 44pt 穿透区
            CGFloat desiredW = [self compactDesiredWidth];
            CGFloat w = MIN(MAX(desiredW, notch.size.width + 24.0), maxW);
            CGFloat x = (b.size.width - w) / 2.0;
            return CGRectMake(x, y, w, h);
        }
        case ANIIslandStateExpanded: {
            // 展开态才使用近全宽卡片（用户主动展开，需容纳标题/正文/按钮）。
            CGFloat h = axs_notchisland_expandedHeight();
            CGFloat y = CGRectGetMaxY(notch) - 14.0;
            return CGRectMake(margin, y, b.size.width - margin * 2, h);
        }
    }
}

// 紧凑胶囊期望宽度：依据当前卡片标题/副标题长度估算，限制在合理区间。
- (CGFloat)compactDesiredWidth {
    CGFloat textW = 0.0;
    if (self.card) {
        NSString *t = self.card.title ?: @"";
        NSString *s = self.card.subtitle ?: @"";
        NSString *longest = t.length >= s.length ? t : s;
        // 中文约 15pt/字，英文约 8pt/字，按字符数粗估并加图标/内边距。
        CGFloat perChar = 13.0;
        textW = longest.length * perChar + 72.0;
    }
    return MAX(150.0, MIN(textW, 300.0));
}

- (CGFloat)cornerRadiusForState:(ANIIslandState)state {
    CGRect notch = axs_notchisland_notchRect(self.notchWOffset, self.notchHOffset);
    switch (state) {
        case ANIIslandStateIdle:
            return (notch.size.height / 2.0) * MAX(0.2, self.notchRoundness);
        case ANIIslandStateCompact:
            return 22.0 * MAX(0.2, self.roundness);
        case ANIIslandStateExpanded:
            return 26.0 * MAX(0.2, self.roundness);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect f = [self frameForState:self.state];
    self.capsuleView.frame = f;
    self.capsuleView.layer.cornerRadius = [self cornerRadiusForState:self.state];
    self.cardView.frame = self.capsuleView.bounds;
    self.nativeContainer.frame = self.capsuleView.bounds;
    if (self.currentHost) {
        self.currentHost.view.frame = self.nativeContainer.bounds;
    }
}

#pragma mark - 触摸穿透：仅胶囊区域接收事件

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.capsuleView.hidden || self.capsuleView.alpha < 0.05) return nil;
    CGPoint p = [self convertPoint:point toView:self.capsuleView];
    if ([self.capsuleView pointInside:p withEvent:event]) {
        // 节流日志：记录触摸被胶囊区域命中的位置/尺寸，定位“顶部滑动被拦截”。
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - self.lastHitLogTime > 1.0) {
            self.lastHitLogTime = now;
            ANILogAlways(@"island hit capsule point=%@ capsule=%@ state=%ld",
                         NSStringFromCGPoint(point), NSStringFromCGRect(self.capsuleView.frame),
                         (long)self.state);
        }
        UIView *hit = [self.capsuleView hitTest:p withEvent:event];
        return hit ?: self.capsuleView;
    }
    return nil;
}

#pragma mark - 手势

- (void)installGestures {
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ani_handleTap:)];
    tap.delegate = self;
    [self.capsuleView addGestureRecognizer:tap];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ani_handleLongPress:)];
    longPress.minimumPressDuration = 0.45;
    longPress.delegate = self;
    [self.capsuleView addGestureRecognizer:longPress];

    UISwipeGestureRecognizer *swipeUp = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(ani_handleSwipeUp:)];
    swipeUp.direction = UISwipeGestureRecognizerDirectionUp;
    swipeUp.delegate = self;
    [self.capsuleView addGestureRecognizer:swipeUp];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

// 点在音乐卡控制按钮（上一首/播放暂停/下一首）上时，不让胶囊的点按手势触发，
// 避免“点播放按钮却同时收起/跳转”。
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *view = touch.view;
    while (view) {
        if ([view isKindOfClass:[UIControl class]]) return NO;
        view = view.superview;
    }
    return YES;
}

- (void)ani_handleTap:(UITapGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateEnded) return;
    [self triggerHaptic:UIImpactFeedbackStyleLight];
    [self resetCollapseTimer];

    if (self.state == ANIIslandStateIdle) {
        if (self.card) [self ani_setState:ANIIslandStateCompact animated:YES];
        return;
    }
    if (self.state == ANIIslandStateCompact) {
        // 有更多内容（进度/详情/原生 host）时展开，否则直接触发卡片动作。
        if (self.card.wantsExpanded || self.card.progressText.length || self.card.nativeHost) {
            [self ani_setState:ANIIslandStateExpanded animated:YES];
        } else {
            [[AxsNotchIslandBus sharedBus] ani_handleTapOnActiveCard];
            [self scheduleCollapse];
        }
        return;
    }
    // Expanded：点按触发来源 App / 播放等动作，随后收起。
    [[AxsNotchIslandBus sharedBus] ani_handleTapOnActiveCard];
    [self ani_setState:ANIIslandStateCompact animated:YES];
    [self scheduleCollapse];
}

- (void)ani_handleLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    if (!self.holdGesture) return;
    [self triggerHaptic:UIImpactFeedbackStyleMedium];
    [self resetCollapseTimer];
    if (self.state == ANIIslandStateExpanded) {
        [self ani_setState:ANIIslandStateCompact animated:YES];
    } else if (self.card) {
        [self ani_setState:ANIIslandStateExpanded animated:YES];
    }
}

- (void)ani_handleSwipeUp:(UISwipeGestureRecognizer *)gr {
    if (!self.swipeUpDismiss) return;
    [self triggerHaptic:UIImpactFeedbackStyleLight];
    [self ani_setState:ANIIslandStateIdle animated:YES];
}

- (void)triggerHaptic:(UIImpactFeedbackStyle)style {
    if (!self.haptics) return;
    UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:style];
    [gen impactOccurred];
}

#pragma mark - 状态切换 / 动画

- (void)ani_setState:(ANIIslandState)state animated:(BOOL)animated {
    if (self.state == state) return;
    ANILogAlways(@"island state %ld->%ld animated=%d capsuleFrame=%@",
                 (long)self.state, (long)state, animated,
                 NSStringFromCGRect(self.capsuleView.frame));
    self.state = state;
    [self.cardView ani_setExpanded:(state == ANIIslandStateExpanded)];
    [self setNeedsLayout];

    if (animated) {
        CGFloat duration = 0.45 / self.speed;
        CGFloat damping = MAX(0.35, MIN(0.95, 0.72 - self.bounciness * 0.18));
        [UIView animateWithDuration:duration delay:0 usingSpringWithDamping:damping
              initialSpringVelocity:0.4 options:UIViewAnimationOptionCurveEaseInOut
                         animations:^{ [self layoutIfNeeded]; } completion:nil];
    } else {
        [self layoutIfNeeded];
    }

    if (state != ANIIslandStateIdle) [self scheduleCollapse];
    else [self.collapseTimer invalidate];
}

- (void)scheduleCollapse {
    [self.collapseTimer invalidate];
    if (self.state == ANIIslandStateIdle) return;
    __weak typeof(self) weakSelf = self;
    self.collapseTimer = [NSTimer scheduledTimerWithTimeInterval:self.autoCollapseDelay repeats:NO block:^(NSTimer *t) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) return;
        // 自动收起：回到 idle（活动数据仍在，新更新会再次弹出）。
        [self ani_setState:ANIIslandStateIdle animated:YES];
    }];
}

- (void)resetCollapseTimer {
    [self scheduleCollapse];
}

#pragma mark - 卡片更新（Bus 回调，主线程）

- (void)ani_updateWithCard:(AxsNotchIslandCard *)card {
    self.card = card;

    if (!card) {
        // 无活动：虚拟刘海则保留 idle 胶囊，否则隐藏。
        if (self.virtualNotch && (self.virtualNotchIdle || self.state == ANIIslandStateIdle)) {
            self.capsuleView.hidden = NO;
            self.cardView.hidden = YES;
            [self ani_removeNativeHost];
            [self ani_setState:ANIIslandStateIdle animated:YES];
        } else {
            self.capsuleView.hidden = YES;
            [self ani_removeNativeHost];
            [self.collapseTimer invalidate];
            self.state = ANIIslandStateIdle;
            self.lastCardIdentifier = nil;
        }
        return;
    }

    self.capsuleView.hidden = NO;
    [self.cardView ani_configureWithCard:card];

    // 原生 host 双轨渲染
    if (self.liveNativeRender && card.nativeHost) {
        [self ani_embedNativeHost:card.nativeHost];
    } else {
        [self ani_removeNativeHost];
        self.cardView.hidden = NO;
    }

    BOOL isNewCard = ![card.identifier isEqualToString:self.lastCardIdentifier];
    self.lastCardIdentifier = card.identifier;

    if (isNewCard) {
        // 新活动/新卡片：从 idle 弹出到 compact（或按建议展开）。
        ANIIslandState target = card.wantsExpanded ? ANIIslandStateExpanded : ANIIslandStateCompact;
        if (self.state == ANIIslandStateIdle) {
            [self ani_setState:target animated:YES];
        } else {
            [self ani_setState:target animated:YES];
        }
    } else {
        // 同一卡片更新（进度/内容）：只刷新，不打断当前展开状态。
        [self setNeedsLayout];
    }
    [self scheduleCollapse];
}

#pragma mark - 原生 host 嵌入

- (void)ani_embedNativeHost:(UIViewController *)host {
    if (!host) return;
    if (self.currentHost != host) {
        [self ani_removeNativeHost];
        self.currentHost = host;
        UIViewController *parent = self.hostParentViewController;
        if (parent && host.parentViewController != parent) {
            [parent addChildViewController:host];
            host.view.frame = self.nativeContainer.bounds;
            host.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [self.nativeContainer addSubview:host.view];
            [host didMoveToParentViewController:parent];
        } else if (host.view.superview != self.nativeContainer) {
            host.view.frame = self.nativeContainer.bounds;
            [self.nativeContainer addSubview:host.view];
        }
    }
    self.nativeContainer.hidden = NO;
    self.cardView.hidden = YES;
    [self setNeedsLayout];
}

- (void)ani_removeNativeHost {
    UIViewController *host = self.currentHost;
    if (host) {
        [host willMoveToParentViewController:nil];
        [host.view removeFromSuperview];
        [host removeFromParentViewController];
        if ([host respondsToSelector:@selector(invalidate)]) {
            @try { ((void (*)(id, SEL))objc_msgSend)(host, @selector(invalidate)); }
            @catch (__unused NSException *e) {}
        }
    }
    self.currentHost = nil;
    self.nativeContainer.hidden = YES;
    self.cardView.hidden = NO;
}

@end
