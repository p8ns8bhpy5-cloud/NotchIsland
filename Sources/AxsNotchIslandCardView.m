#import "AxsNotchIslandCardView.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandBus.h"

#pragma mark - 图标获取（SpringBoard 私有图标缓存，失败回退占位）

static UIImage *ani_iconForBundleID(NSString *bundleID, CGFloat scale) {
    if (bundleID.length == 0) return nil;
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:sel]) {
        @try {
            UIImage *img = ((UIImage *(*)(id, SEL, NSString *, NSInteger, CGFloat))objc_msgSend)(
                [UIImage class], sel, bundleID, 0, scale);
            if (img) return img;
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

#pragma mark - Waveform

@interface AxsNotchIslandWaveformView ()
@property (nonatomic, strong) NSMutableArray<UIView *> *bars;
@property (nonatomic, assign) BOOL playing;
@end

@implementation AxsNotchIslandWaveformView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _bars = [NSMutableArray array];
        self.backgroundColor = [UIColor clearColor];
        for (NSInteger i = 0; i < 5; i++) {
            UIView *bar = [[UIView alloc] init];
            bar.backgroundColor = [UIColor whiteColor];
            bar.layer.cornerRadius = 1.5;
            bar.layer.anchorPoint = CGPointMake(0.5, 0.5);
            [self addSubview:bar];
            [_bars addObject:bar];
        }
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat gap = 3;
    CGFloat barW = (w - gap * 4) / 5.0;
    for (NSInteger i = 0; i < self.bars.count; i++) {
        UIView *bar = self.bars[i];
        bar.frame = CGRectMake(i * (barW + gap), 0, barW, h);
        bar.center = CGPointMake(bar.center.x, h / 2.0);
    }
    [self applyAnimation];
}

- (void)ani_setPlaying:(BOOL)playing {
    _playing = playing;
    [self applyAnimation];
}

- (void)applyAnimation {
    for (NSInteger i = 0; i < self.bars.count; i++) {
        UIView *bar = self.bars[i];
        [bar.layer removeAllAnimations];
        if (!_playing) {
            bar.transform = CGAffineTransformMakeScale(1, 0.35);
            continue;
        }
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"];
        anim.fromValue = @0.3;
        anim.toValue = @1.0;
        anim.duration = 0.5 + (i % 3) * 0.18;
        anim.autoreverses = YES;
        anim.repeatCount = HUGE_VALF;
        anim.beginTime = CACurrentMediaTime() + i * 0.09;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [bar.layer addAnimation:anim forKey:@"wave"];
    }
}

@end

#pragma mark - CardView

@interface AxsNotchIslandCardView ()
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIView *progressTrack;
@property (nonatomic, strong) UIView *progressFill;
@property (nonatomic, strong) UILabel *progressLabel;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) AxsNotchIslandWaveformView *waveform;
@property (nonatomic, strong) UIButton *prevButton;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, assign) BOOL expanded;
@property (nonatomic, strong) AxsNotchIslandCard *card;
@end

@implementation AxsNotchIslandCardView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        // 容器默认不拦截，但音乐控制按钮需要可点；按钮自身会接管命中。
        self.userInteractionEnabled = YES;

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.clipsToBounds = YES;
        _iconView.layer.cornerRadius = 9;
        _iconView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        _titleLabel.numberOfLines = 1;
        [self addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] init];
        _subtitleLabel.textColor = [UIColor colorWithWhite:1 alpha:0.62];
        _subtitleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        _subtitleLabel.numberOfLines = 1;
        [self addSubview:_subtitleLabel];

        _detailLabel = [[UILabel alloc] init];
        _detailLabel.textColor = [UIColor colorWithWhite:1 alpha:0.5];
        _detailLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
        _detailLabel.numberOfLines = 1;
        [self addSubview:_detailLabel];

        _progressTrack = [[UIView alloc] init];
        _progressTrack.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
        _progressTrack.layer.cornerRadius = 2;
        [self addSubview:_progressTrack];

        _progressFill = [[UIView alloc] init];
        _progressFill.backgroundColor = [UIColor whiteColor];
        _progressFill.layer.cornerRadius = 2;
        [_progressTrack addSubview:_progressFill];

        _progressLabel = [[UILabel alloc] init];
        _progressLabel.textColor = [UIColor colorWithWhite:1 alpha:0.7];
        _progressLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
        _progressLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_progressLabel];

        _elapsedLabel = [[UILabel alloc] init];
        _elapsedLabel.textColor = [UIColor colorWithWhite:1 alpha:0.55];
        _elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
        [self addSubview:_elapsedLabel];

        _durationLabel = [[UILabel alloc] init];
        _durationLabel.textColor = [UIColor colorWithWhite:1 alpha:0.55];
        _durationLabel.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
        _durationLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_durationLabel];

        _waveform = [[AxsNotchIslandWaveformView alloc] init];
        [self addSubview:_waveform];

        // 音乐控制按钮（展开态显示）。
        _prevButton = [self mediaButtonWithImageName:@"backward.fill" action:@selector(prevTapped)];
        _playPauseButton = [self mediaButtonWithImageName:@"pause.fill" action:@selector(playPauseTapped)];
        _nextButton = [self mediaButtonWithImageName:@"forward.fill" action:@selector(nextTapped)];
        [self addSubview:_prevButton];
        [self addSubview:_playPauseButton];
        [self addSubview:_nextButton];
    }
    return self;
}

- (UIButton *)mediaButtonWithImageName:(NSString *)name action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    UIImage *img = [UIImage systemImageNamed:name];
    [btn setImage:img forState:UIControlStateNormal];
    btn.tintColor = [UIColor whiteColor];
    btn.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    btn.layer.cornerRadius = 18;
    btn.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    btn.hidden = YES;
    return btn;
}

- (void)prevTapped {
    [[AxsNotchIslandBus sharedBus] ani_handleMediaCommand:ANIMediaCommandPreviousTrack];
}
- (void)playPauseTapped {
    [[AxsNotchIslandBus sharedBus] ani_handleMediaCommand:ANIMediaCommandPlayPause];
}
- (void)nextTapped {
    [[AxsNotchIslandBus sharedBus] ani_handleMediaCommand:ANIMediaCommandNextTrack];
}

- (void)ani_setExpanded:(BOOL)expanded {
    _expanded = expanded;
    [self setNeedsLayout];
}

- (void)ani_configureWithCard:(AxsNotchIslandCard *)card {
    _card = card;

    // 封面优先：artworkImage（MediaRemote 取到的专辑封面）> bundleID 图标 > 首字符占位。
    if (card.artworkImage) {
        self.iconView.image = card.artworkImage;
        self.iconView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
        [self.iconView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    } else if (card.iconImage) {
        self.iconView.image = card.iconImage;
    } else {
        UIImage *icon = ani_iconForBundleID(card.iconBundleID, [UIScreen mainScreen].scale);
        self.iconView.image = icon;
        if (!icon && card.title.length) {
            self.iconView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
            self.iconView.layer.cornerRadius = 9;
            UILabel *initial = [[UILabel alloc] init];
            initial.text = [card.title substringToIndex:1].uppercaseString;
            initial.textColor = [UIColor whiteColor];
            initial.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
            initial.textAlignment = NSTextAlignmentCenter;
            initial.tag = 991;
            [self.iconView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
            [self.iconView addSubview:initial];
        } else {
            [self.iconView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
            self.iconView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
        }
    }

    self.titleLabel.text = card.title.length ? card.title : @"刘海灵动岛";
    self.subtitleLabel.text = card.subtitle;
    self.detailLabel.text = card.detail;

    BOOL isMedia = (card.kind == ANICardKindMedia);
    BOOL hasProgress = !isnan(card.progress) && card.progress >= 0 && card.progress <= 1;
    BOOL showControls = isMedia && card.showMediaControls;

    // 进度条：音乐卡展开态显示；其他卡按 progress 显示。
    self.progressTrack.hidden = !(hasProgress && (_expanded || !isMedia));
    self.progressLabel.hidden = !(card.progressText.length && (!isMedia || !_expanded));
    self.progressLabel.text = card.progressText;
    if (hasProgress) {
        CGFloat p = MAX(0, MIN(1, card.progress));
        self.progressFill.tag = (NSInteger)(p * 1000);
    }

    // 音乐时间标签（展开态）。
    if (isMedia && _expanded && card.duration > 0) {
        self.elapsedLabel.hidden = NO;
        self.durationLabel.hidden = NO;
        self.elapsedLabel.text = [self formattedTime:card.elapsed];
        self.durationLabel.text = [NSString stringWithFormat:@"-%@", [self formattedTime:MAX(0, card.duration - card.elapsed)]];
    } else {
        self.elapsedLabel.hidden = YES;
        self.durationLabel.hidden = YES;
    }

    // 波形：compact 音乐卡右侧显示跳动波形；展开态隐藏（改用控制按钮）。
    self.waveform.hidden = !(isMedia && !_expanded);
    [self.waveform ani_setPlaying:isMedia && card.isPlaying];

    // 控制按钮：仅展开的音乐卡显示。
    self.prevButton.hidden = !(showControls && _expanded);
    self.playPauseButton.hidden = !(showControls && _expanded);
    self.nextButton.hidden = !(showControls && _expanded);
    if (showControls && _expanded) {
        UIImage *pp = [UIImage systemImageNamed:card.isPlaying ? @"pause.fill" : @"play.fill"];
        [self.playPauseButton setImage:pp forState:UIControlStateNormal];
    }

    [self setNeedsLayout];
}

- (NSString *)formattedTime:(NSTimeInterval)t {
    if (!isfinite(t) || t < 0) t = 0;
    NSInteger s = (NSInteger)t;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(s / 60), (long)(s % 60)];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width;
    CGFloat H = self.bounds.size.height;
    CGFloat pad = 14;
    CGFloat iconSize = _expanded ? 46 : 36;
    CGFloat iconX = pad;
    CGFloat iconY = (H - iconSize) / 2.0;
    self.iconView.frame = CGRectMake(iconX, iconY, iconSize, iconSize);
    for (UIView *sub in self.iconView.subviews) {
        sub.frame = self.iconView.bounds;
    }

    BOOL isMedia = (self.card.kind == ANICardKindMedia);
    CGFloat textX = iconX + iconSize + 12;

    // 展开的音乐卡：右侧留三个按钮的位置。
    CGFloat rightReserve = (isMedia && _expanded && self.card.showMediaControls) ? 118 : 64;
    CGFloat textW = W - textX - pad - rightReserve;

    CGFloat titleH = 18;
    CGFloat subH = 15;
    CGFloat detailH = (_expanded && !isMedia) ? 14 : 0;
    CGFloat progressH = (!self.progressTrack.hidden) ? 16 : 0;
    CGFloat timeH = (isMedia && _expanded && self.card.duration > 0) ? 14 : 0;

    CGFloat totalTextH = titleH + subH + detailH + progressH + timeH;
    CGFloat ty = (H - totalTextH) / 2.0;
    self.titleLabel.frame = CGRectMake(textX, ty, textW, titleH);
    self.subtitleLabel.frame = CGRectMake(textX, ty + titleH, textW, subH);
    if (_expanded && !isMedia) {
        self.detailLabel.frame = CGRectMake(textX, ty + titleH + subH, textW, detailH);
        self.detailLabel.hidden = self.detailLabel.text.length == 0;
    } else {
        self.detailLabel.frame = CGRectZero;
        self.detailLabel.hidden = YES;
    }

    // 进度条（展开态音乐卡 / 其他卡展开）。
    if (!self.progressTrack.hidden) {
        CGFloat trackY = ty + titleH + subH + detailH + 2;
        self.progressTrack.frame = CGRectMake(textX, trackY, textW, 4);
        NSInteger pTag = self.progressFill.tag;
        CGFloat p = pTag / 1000.0;
        self.progressFill.frame = CGRectMake(0, 0, self.progressTrack.bounds.size.width * p, 4);
        // 时间标签在进度条下方两侧。
        if (!self.elapsedLabel.hidden) {
            CGFloat timeY = trackY + 6;
            self.elapsedLabel.frame = CGRectMake(textX, timeY, 60, 12);
            self.durationLabel.frame = CGRectMake(textX + textW - 60, timeY, 60, 12);
        }
    }

    // 右侧 compact 波形 / 进度文本。
    if (!self.waveform.hidden) {
        self.waveform.frame = CGRectMake(W - pad - 34, (H - 20) / 2.0, 34, 20);
        self.progressLabel.hidden = YES;
    } else if (!self.progressLabel.hidden) {
        self.progressLabel.frame = CGRectMake(W - pad - 64, (H - 16) / 2.0, 64, 16);
    }

    // 展开态音乐控制按钮：右对齐横排居中。
    if (!self.prevButton.hidden) {
        CGFloat btn = 36;
        CGFloat gap = 8;
        CGFloat totalW = btn * 3 + gap * 2;
        CGFloat startX = W - pad - totalW;
        CGFloat btnY = (H - btn) / 2.0;
        self.prevButton.frame = CGRectMake(startX, btnY, btn, btn);
        self.playPauseButton.frame = CGRectMake(startX + btn + gap, btnY, btn, btn);
        self.nextButton.frame = CGRectMake(startX + (btn + gap) * 2, btnY, btn, btn);
        self.playPauseButton.layer.cornerRadius = btn / 2.0;
        self.prevButton.layer.cornerRadius = btn / 2.0;
        self.nextButton.layer.cornerRadius = btn / 2.0;
    }
}

@end
