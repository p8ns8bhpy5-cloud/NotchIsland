#import "AxsNotchIslandCardView.h"
#import "AxsNotchIslandCommon.h"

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
@property (nonatomic, strong) AxsNotchIslandWaveformView *waveform;
@property (nonatomic, assign) BOOL expanded;
@end

@implementation AxsNotchIslandCardView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;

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
        _progressFill.backgroundColor = [UIColor systemBlueColor];
        _progressFill.layer.cornerRadius = 2;
        [_progressTrack addSubview:_progressFill];

        _progressLabel = [[UILabel alloc] init];
        _progressLabel.textColor = [UIColor colorWithWhite:1 alpha:0.7];
        _progressLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
        _progressLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_progressLabel];

        _waveform = [[AxsNotchIslandWaveformView alloc] init];
        [self addSubview:_waveform];
    }
    return self;
}

- (void)ani_setExpanded:(BOOL)expanded {
    _expanded = expanded;
    [self setNeedsLayout];
}

- (void)ani_configureWithCard:(AxsNotchIslandCard *)card {
    _card = card;
    if (card.iconImage) {
        self.iconView.image = card.iconImage;
    } else {
        UIImage *icon = ani_iconForBundleID(card.iconBundleID, [UIScreen mainScreen].scale);
        self.iconView.image = icon;
        if (!icon && card.title.length) {
            // 占位：首字符色块。
            self.iconView.image = nil;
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

    BOOL hasProgress = !isnan(card.progress) && card.progress >= 0 && card.progress <= 1;
    self.progressTrack.hidden = !hasProgress;
    self.progressLabel.hidden = !(card.progressText.length || hasProgress);
    self.progressLabel.text = card.progressText;
    if (hasProgress) {
        CGFloat p = MAX(0, MIN(1, card.progress));
        self.progressFill.frame = CGRectMake(0, 0, 0, 4); // layoutSubviews 里按比例重设
        self.progressFill.tag = (NSInteger)(p * 1000);
    }

    BOOL isMedia = (card.kind == ANICardKindMedia);
    self.waveform.hidden = !isMedia;
    [self.waveform ani_setPlaying:isMedia && card.persistent];

    [self setNeedsLayout];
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

    CGFloat textX = iconX + iconSize + 12;
    CGFloat rightW = 64;
    CGFloat textW = W - textX - pad - rightW;

    CGFloat titleH = 18;
    CGFloat subH = 15;
    CGFloat detailH = _expanded ? 14 : 0;
    CGFloat progressH = (_expanded && !self.progressTrack.hidden) ? 18 : 0;

    CGFloat totalTextH = titleH + subH + detailH + progressH;
    CGFloat ty = (H - totalTextH) / 2.0;
    self.titleLabel.frame = CGRectMake(textX, ty, textW, titleH);
    self.subtitleLabel.frame = CGRectMake(textX, ty + titleH, textW, subH);
    if (_expanded) {
        self.detailLabel.frame = CGRectMake(textX, ty + titleH + subH, textW, detailH);
        self.detailLabel.hidden = self.detailLabel.text.length == 0;
    } else {
        self.detailLabel.frame = CGRectZero;
        self.detailLabel.hidden = YES;
    }

    // 右侧波形 / 进度文本
    if (!self.waveform.hidden) {
        self.waveform.frame = CGRectMake(W - pad - 34, (H - 20) / 2.0, 34, 20);
        self.progressLabel.hidden = YES;
    } else if (!self.progressLabel.hidden) {
        self.progressLabel.frame = CGRectMake(W - pad - rightW, (H - 16) / 2.0, rightW, 16);
    }

    // 进度条（展开时显示在底部）
    if (!self.progressTrack.hidden) {
        CGFloat trackY = H - 12;
        self.progressTrack.frame = CGRectMake(textX, trackY, W - textX - pad, 4);
        NSInteger pTag = self.progressFill.tag;
        CGFloat p = pTag / 1000.0;
        self.progressFill.frame = CGRectMake(0, 0, self.progressTrack.bounds.size.width * p, 4);
    }
}

@end
