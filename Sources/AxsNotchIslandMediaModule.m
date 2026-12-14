#import "AxsNotchIslandMediaModule.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandCommon.h"
#import <dlfcn.h>

// MediaRemote 私有 C API 函数指针（运行时 dlsym，缺失则静默降级）。
typedef void (*ANI_MRRegisterFn)(dispatch_queue_t queue);
typedef void (*ANI_MRGetInfoFn)(dispatch_queue_t queue, void (^completion)(NSDictionary *info));
typedef void (*ANI_MRGetPlayingFn)(dispatch_queue_t queue, void (^completion)(BOOL playing));
typedef void (*ANI_MRSendCommandFn)(NSInteger command, NSDictionary *options);

@interface AxsNotchIslandMediaModule ()
@property (nonatomic, assign) ANI_MRRegisterFn registerFn;
@property (nonatomic, assign) ANI_MRGetInfoFn getInfoFn;
@property (nonatomic, assign) ANI_MRGetPlayingFn getPlayingFn;
@property (nonatomic, assign) ANI_MRSendCommandFn sendCommandFn;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, strong) UIImage *artwork;
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, assign) BOOL hasInfo;
@property (nonatomic, assign) NSTimeInterval elapsed;
@property (nonatomic, assign) NSTimeInterval duration;
@end

@implementation AxsNotchIslandMediaModule

+ (instancetype)sharedModule {
    static AxsNotchIslandMediaModule *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = [[self alloc] init];
        m.moduleID = @"media";
        m.moduleTitle = @"音乐";
        m.enabledKey = ANIKeyMedia;
    });
    return m;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _playing = NO;
        _hasInfo = NO;
        _elapsed = 0;
        _duration = 0;
        [self resolveSymbols];
    }
    return self;
}

- (void)resolveSymbols {
    void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW | RTLD_LOCAL);
    if (!handle) handle = RTLD_DEFAULT;
    _registerFn = (ANI_MRRegisterFn)dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications");
    _getInfoFn = (ANI_MRGetInfoFn)dlsym(handle, "MRMediaRemoteGetNowPlayingInfo");
    _getPlayingFn = (ANI_MRGetPlayingFn)dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    _sendCommandFn = (ANI_MRSendCommandFn)dlsym(handle, "MRMediaRemoteSendCommand");
    ANILogAlways(@"MediaRemote symbols reg=%d info=%d playing=%d cmd=%d",
           _registerFn != NULL, _getInfoFn != NULL, _getPlayingFn != NULL, _sendCommandFn != NULL);
}

// 读取 MediaRemote 框架里的 CFString 常量（符号地址处存的是 CFStringRef）。
static NSString *ani_mrConstant(NSString *name) {
    void *sym = dlsym(RTLD_DEFAULT, name.UTF8String);
    if (!sym) return nil;
    CFStringRef ref = *(CFStringRef *)sym;
    return ref ? (__bridge NSString *)ref : nil;
}

- (void)ani_start {
    if (![self ani_isEnabled]) return;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    NSArray<NSString *> *names = @[
        @"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
        @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
        @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
        @"kMRMediaRemoteNowPlayingApplicationPlaybackStateDidChangeNotification",
        @"kMRMediaRemoteNowPlayingInfoPlaybackRateDidChangeNotification",
    ];
    for (NSString *name in names) {
        [nc addObserver:self selector:@selector(mediaDidChange:) name:name object:nil];
    }
    if (_registerFn) _registerFn(dispatch_get_main_queue());
    // 注册后稍等系统推送一次，再主动拉取，避免首帧为空。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refresh];
    });
    [self refresh];
    ANILogAlways(@"media module started");
}

- (void)ani_stop {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self clearAllCards];
}

- (void)ani_configurationDidChange {
    if (![self ani_isEnabled]) [self clearAllCards];
    else [self publish];
}

- (void)mediaDidChange:(NSNotification *)note {
    ANILog(@"media notification %@", note.name);
    [self refresh];
}

- (void)refresh {
    if (![self ani_isEnabled]) return;
    if (_getInfoFn) {
        __weak typeof(self) weakSelf = self;
        _getInfoFn(dispatch_get_main_queue(), ^(NSDictionary *info) {
            [weakSelf applyInfo:info];
        });
    }
    if (_getPlayingFn) {
        __weak typeof(self) weakSelf = self;
        _getPlayingFn(dispatch_get_main_queue(), ^(BOOL playing) {
            weakSelf.playing = playing;
            [weakSelf publish];
        });
    }
}

- (void)applyInfo:(NSDictionary *)info {
    if (![info isKindOfClass:[NSDictionary class]]) {
        ANILogAlways(@"media info empty/not dict: %@", NSStringFromClass([info class]));
        self.hasInfo = NO;
        [self publish];
        return;
    }

    NSString *titleKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoTitle") ?: @"title";
    NSString *artistKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoArtist") ?: @"artist";
    NSString *albumKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoAlbum") ?: @"albumTitle";
    NSString *rateKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoPlaybackRate") ?: @"playbackRate";
    NSString *elapsedKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoElapsedTime") ?: @"elapsedTime";
    NSString *durationKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoDuration") ?: @"duration";
    NSString *bundleKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoClientPropertiesIdentifier") ?: @"clientIdentifier";
    NSString *artworkDataKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoArtworkData") ?: @"artworkData";

    NSString *title = info[titleKey];
    NSString *artist = info[artistKey];
    if (![title isKindOfClass:[NSString class]] || title.length == 0) {
        title = info[@"title"];
        artist = artist ?: info[@"artist"];
    }
    self.title = [title isKindOfClass:[NSString class]] ? title : nil;
    self.artist = [artist isKindOfClass:[NSString class]] ? artist : nil;
    self.album = [info[albumKey] isKindOfClass:[NSString class]] ? info[albumKey] : nil;

    // bundleID：clientPropertiesIdentifier 通常是播放 App 的 bundleID（如 com.apple.Music）。
    NSString *bundle = info[bundleKey];
    if ([bundle isKindOfClass:[NSString class]] && bundle.length) {
        self.bundleID = bundle;
    } else if (!self.bundleID) {
        self.bundleID = @"com.apple.Music";
    }

    NSNumber *rate = info[rateKey];
    if ([rate isKindOfClass:[NSNumber class]]) self.playing = rate.doubleValue > 0.01;

    NSNumber *elapsed = info[elapsedKey];
    if ([elapsed isKindOfClass:[NSNumber class]]) self.elapsed = elapsed.doubleValue;
    NSNumber *duration = info[durationKey];
    if ([duration isKindOfClass:[NSNumber class]]) self.duration = duration.doubleValue;

    // 封面：优先 artworkData（NSData），其次 artwork 字典里的 data。
    UIImage *art = nil;
    id artData = info[artworkDataKey];
    if ([artData isKindOfClass:[NSData class]]) {
        art = [UIImage imageWithData:artData];
    } else if ([artData isKindOfClass:[NSDictionary class]]) {
        NSData *data = artData[@"data"] ?: artData[@"artworkData"];
        if ([data isKindOfClass:[NSData class]]) art = [UIImage imageWithData:data];
    }
    if (!art) {
        // 某些系统版本把封面放在 kMRMediaRemoteNowPlayingInfoArtwork 字典。
        id artwork = info[ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoArtwork") ?: @"artwork"];
        if ([artwork isKindOfClass:[NSDictionary class]]) {
            NSData *data = artwork[@"artworkData"] ?: artwork[@"data"];
            if ([data isKindOfClass:[NSData class]]) art = [UIImage imageWithData:data];
        }
    }
    self.artwork = art;

    self.hasInfo = self.title.length > 0;
    ANILogAlways(@"media info title=%@ artist=%@ bundle=%@ playing=%d elapsed=%.1f/%.1f art=%@ keys=%lu",
                 self.title, self.artist, self.bundleID, self.playing,
                 self.elapsed, self.duration, art ? @"yes" : @"no", (unsigned long)info.count);
    [self publish];
}

- (void)publish {
    if (![self ani_isEnabled]) { [self clearAllCards]; return; }
    if (!self.hasInfo || self.title.length == 0) {
        ANILogAlways(@"media clear: no now-playing info (hasInfo=%d titleLen=%lu)",
                     self.hasInfo, (unsigned long)self.title.length);
        [self clearAllCards];
        return;
    }
    // 暂停时按配置决定是否保留。
    if (!self.playing && ![AxsNotchIslandKeys boolForKey:ANIKeyPausedMedia]) {
        ANILogAlways(@"media clear: paused and pausedMedia=NO, release island");
        [self clearAllCards];
        return;
    }

    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindMedia
                                                      moduleID:[self ani_moduleIdentifier]
                                                   identifier:@"nowPlaying"];
    card.title = [AxsNotchIslandKeys boolForKey:ANIKeyMediaTitle] ? self.title : @"正在播放";
    card.subtitle = self.artist.length ? self.artist : (self.playing ? @"正在播放" : @"已暂停");
    card.iconBundleID = self.bundleID ?: @"com.apple.Music";
    card.artworkImage = self.artwork;
    card.isPlaying = self.playing;
    card.showMediaControls = YES;
    card.elapsed = self.elapsed;
    card.duration = self.duration;
    if (self.duration > 0) {
        card.progress = MAX(0, MIN(1, self.elapsed / self.duration));
        card.progressText = [self formattedTime:self.elapsed];
    } else {
        card.progress = NAN;
        card.progressText = self.playing ? @"播放中" : @"已暂停";
    }
    card.persistent = YES;
    // 音乐卡优先级高于普通实时活动(95)，确保播放音乐时由音乐卡接管，而非 MediaRemoteUI 占位卡。
    card.priority = 100;
    card.actionBundleID = self.bundleID ?: @"com.apple.Music";
    card.wantsExpanded = NO;
    [self publishCard:card];
}

- (NSString *)formattedTime:(NSTimeInterval)t {
    if (!isfinite(t) || t < 0) t = 0;
    NSInteger s = (NSInteger)t;
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(s / 60), (long)(s % 60)];
}

- (void)ani_handleCardTap:(AxsNotchIslandCard *)card {
    // 点卡片主体：若开启“点波形播放/暂停”则切换，否则打开来源 App。
    if ([AxsNotchIslandKeys boolForKey:ANIKeyTapWaveform] && _sendCommandFn) {
        _sendCommandFn(ANIMediaCommandPlayPause, nil);
        // 乐观更新，等系统通知再校正。
        self.playing = !self.playing;
        [self publish];
    } else {
        [AxsNotchIslandModuleBase ani_openBundleID:card.actionBundleID];
    }
}

- (void)ani_handleMediaCommand:(ANIMediaCommand)command card:(AxsNotchIslandCard *)card {
    if (!_sendCommandFn) {
        ANILogAlways(@"media command %ld ignored: no sendCommand symbol", (long)command);
        return;
    }
    ANILogAlways(@"media command %ld", (long)command);
    _sendCommandFn((NSInteger)command, nil);
    if (command == ANIMediaCommandPlayPause) {
        self.playing = !self.playing;
        [self publish];
    }
    // 切歌后系统会推送 info 变更，refresh 会刷新封面/进度。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refresh];
    });
}

@end
