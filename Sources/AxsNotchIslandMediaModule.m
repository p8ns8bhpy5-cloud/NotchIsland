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
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, assign) BOOL hasInfo;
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
    ANILog(@"MediaRemote symbols reg=%d info=%d playing=%d cmd=%d",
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
    ];
    for (NSString *name in names) {
        [nc addObserver:self selector:@selector(mediaDidChange:) name:name object:nil];
    }
    if (_registerFn) _registerFn(dispatch_get_main_queue());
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
        self.hasInfo = NO;
        [self publish];
        return;
    }
    NSString *titleKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoTitle") ?: @"title";
    NSString *artistKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoArtist") ?: @"artist";
    NSString *albumKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoAlbum") ?: @"albumTitle";
    NSString *rateKey = ani_mrConstant(@"kMRMediaRemoteNowPlayingInfoPlaybackRate") ?: @"playbackRate";

    NSString *title = info[titleKey];
    NSString *artist = info[artistKey];
    if (![title isKindOfClass:[NSString class]] || title.length == 0) {
        title = info[@"title"];
        artist = artist ?: info[@"artist"];
    }
    self.title = [title isKindOfClass:[NSString class]] ? title : nil;
    self.artist = [artist isKindOfClass:[NSString class]] ? artist : nil;
    NSNumber *rate = info[rateKey];
    if ([rate isKindOfClass:[NSNumber class]]) self.playing = rate.doubleValue > 0.01;
    self.hasInfo = self.title.length > 0;
    (void)albumKey;
    [self publish];
}

- (void)publish {
    if (![self ani_isEnabled]) { [self clearAllCards]; return; }
    if (!self.hasInfo || self.title.length == 0) {
        [self clearAllCards];
        return;
    }
    // 暂停时按配置决定是否保留。
    if (!self.playing && ![AxsNotchIslandKeys boolForKey:ANIKeyPausedMedia]) {
        [self clearAllCards];
        return;
    }

    AxsNotchIslandCard *card = [AxsNotchIslandCard cardWithKind:ANICardKindMedia
                                                      moduleID:[self ani_moduleIdentifier]
                                                   identifier:@"nowPlaying"];
    card.title = [AxsNotchIslandKeys boolForKey:ANIKeyMediaTitle] ? self.title : @"正在播放";
    card.subtitle = self.artist.length ? self.artist : (self.playing ? @"正在播放" : @"已暂停");
    card.iconBundleID = self.bundleID ?: @"com.apple.Music";
    card.persistent = YES;
    card.priority = 80;
    card.actionBundleID = self.bundleID ?: @"com.apple.Music";
    card.progressText = self.playing ? @"播放中" : @"已暂停";
    [self publishCard:card];
}

- (void)ani_handleCardTap:(AxsNotchIslandCard *)card {
    // 点波形/卡片：切换播放暂停（MRMediaRemoteCommandTogglePlayPause = 2）。
    if ([AxsNotchIslandKeys boolForKey:ANIKeyTapWaveform] && _sendCommandFn) {
        _sendCommandFn(2, nil);
    } else {
        [AxsNotchIslandModuleBase ani_openBundleID:card.actionBundleID];
    }
}

@end
