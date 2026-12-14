#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandConfig.h"

// 总开关 / 诊断
NSString *const ANIKeyEnabled = @"enabled";
NSString *const ANIKeyDebugLog = @"debugLog";

// 通用行为
NSString *const ANIKeyHideWhenAppActive = @"hideWhenAppActive";
NSString *const ANIKeyHideFromCapture = @"hideFromCapture";
NSString *const ANIKeyFadeStatusBar = @"fadeStatusBar";
NSString *const ANIKeyAutoCollapseDelay = @"autoCollapseDelay";
NSString *const ANIKeyMinimizeDelay = @"minimizeDelay";

// 外观
NSString *const ANIKeyCompactStyle = @"compactStyle";
NSString *const ANIKeyHighlight = @"highlight";
NSString *const ANIKeyHighlightOpacity = @"highlightOpacity";
NSString *const ANIKeyRoundness = @"roundness";
NSString *const ANIKeySidesWidth = @"sidesWidth";
NSString *const ANIKeyChinHeight = @"chinHeight";
NSString *const ANIKeyExpandedMargin = @"expandedMargin";
NSString *const ANIKeyFontStyle = @"fontStyle";
NSString *const ANIKeyShrinkText = @"shrinkText";
NSString *const ANIKeyBlurStrength = @"blurStrength";
NSString *const ANIKeyModernize = @"modernize";

// 动效
NSString *const ANIKeyBounciness = @"bounciness";
NSString *const ANIKeyAnimationSpeed = @"animationSpeed";
NSString *const ANIKeyStretchiness = @"stretchiness";
NSString *const ANIKeyHaptics = @"haptics";
NSString *const ANIKeyMorphNotch = @"morphNotch";
NSString *const ANIKeySizeBasedSpeed = @"sizeBasedSpeed";

// 手势
NSString *const ANIKeyNotchPeek = @"notchPeek";
NSString *const ANIKeyHoldGesture = @"holdGesture";
NSString *const ANIKeyTapWaveform = @"tapWaveform";
NSString *const ANIKeySwipeUpDismiss = @"swipeUpDismiss";
NSString *const ANIKeyTapOpensApp = @"tapOpensApp";

// 刘海校准
NSString *const ANIKeyNotchWidthOffset = @"notchWidthOffset";
NSString *const ANIKeyNotchHeightOffset = @"notchHeightOffset";
NSString *const ANIKeyNotchRoundness = @"notchRoundness";
NSString *const ANIKeyVirtualNotch = @"virtualNotch";
NSString *const ANIKeyVirtualNotchIdle = @"virtualNotchIdle";
NSString *const ANIKeyLandscapeStyle = @"landscapeStyle";

// 实时活动
NSString *const ANIKeyLiveActivities = @"expLiveActivities";
NSString *const ANIKeyLiveMinimized = @"expLiveMinimized";
NSString *const ANIKeyLiveNativeRender = @"liveNativeRender";
NSString *const ANIKeyLiveShowIcon = @"liveShowIcon";
NSString *const ANIKeyLiveMaxActivities = @"liveMaxActivities";

// Activities
NSString *const ANIKeyMedia = @"media";
NSString *const ANIKeyMediaGlow = @"musicGlow";
NSString *const ANIKeyMediaTitle = @"mediaTitle";
NSString *const ANIKeyPausedMedia = @"pausedMedia";
NSString *const ANIKeyCalls = @"calls";
NSString *const ANIKeyExpandIncomingCalls = @"expandIncomingCalls";
NSString *const ANIKeyCallTimeLeading = @"callTimeLeading";
NSString *const ANIKeyHideCallBanner = @"hideCallBanner";
NSString *const ANIKeyMissedCalls = @"missedCalls";
NSString *const ANIKeyVolumeSystem = @"expVolumeSystem";
NSString *const ANIKeyTimer = @"timer";
NSString *const ANIKeyRecording = @"recording";
NSString *const ANIKeyHideRecordingPill = @"hideRecordingPill";
NSString *const ANIKeySensorDot = @"sensorDot";
NSString *const ANIKeyMirroring = @"mirroring";
NSString *const ANIKeyFlashlight = @"flashlight";
NSString *const ANIKeyFlashlightBeam = @"expFlashlightBeam";
NSString *const ANIKeyFlashlightModern = @"expFlashlightModern";
NSString *const ANIKeyFlashlightLiveColour = @"expFlashlightLiveColour";
NSString *const ANIKeyAppInstalls = @"appInstalls";

// Notices
NSString *const ANIKeyCharging = @"charging";
NSString *const ANIKeyBattery = @"battery";
NSString *const ANIKeyLowPower = @"lowPower";
NSString *const ANIKeyRinger = @"ringer";
NSString *const ANIKeyReplaceRingerHUD = @"replaceRingerHUD";
NSString *const ANIKeyBluetooth = @"bluetooth";
NSString *const ANIKeyWiFi = @"wifi";
NSString *const ANIKeyAirplane = @"airplane";
NSString *const ANIKeyHotspot = @"expHotspot";
NSString *const ANIKeyFocus = @"focus";
NSString *const ANIKeyScreenshot = @"screenshot";
NSString *const ANIKeyRotationLock = @"rotationLock";
NSString *const ANIKeyUnlock = @"unlock";
NSString *const ANIKeyUnlockRealOnly = @"unlockRealOnly";
NSString *const ANIKeyBiometrics = @"expBiometrics";
NSString *const ANIKeyGreeting = @"greeting";
NSString *const ANIKeyGreetingEveryUnlock = @"greetingEveryUnlock";
NSString *const ANIKeySpecialDays = @"specialDays";
NSString *const ANIKeyUpdateAlerts = @"updateAlerts";

// 实验
NSString *const ANIKeyExpAlertNotch = @"expAlertNotch";
NSString *const ANIKeyExpClipboard = @"expClipboard";
NSString *const ANIKeyExpClearStatusBar = @"expClearStatusBar";
NSString *const ANIKeyExpNotifNotch = @"expNotifNotch";
NSString *const ANIKeyExpOneSide = @"expOneSide";
NSString *const ANIKeyExpShazam = @"expShazam";

NSDictionary<NSString *, id> *AxsNotchIslandDefaults(void) {
    static NSDictionary *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = @{
            // 总开关默认关闭（遵循 Axs 面板约定）；打开后实时活动默认启用。
            ANIKeyEnabled: @NO,
            ANIKeyDebugLog: @NO,

            ANIKeyHideWhenAppActive: @YES,
            ANIKeyHideFromCapture: @NO,
            ANIKeyFadeStatusBar: @YES,
            ANIKeyAutoCollapseDelay: @5.0,
            ANIKeyMinimizeDelay: @3.0,

            ANIKeyCompactStyle: @2,
            ANIKeyHighlight: @YES,
            ANIKeyHighlightOpacity: @0.65,
            ANIKeyRoundness: @1.0,
            ANIKeySidesWidth: @46.0,
            ANIKeyChinHeight: @30.0,
            ANIKeyExpandedMargin: @8.0,
            ANIKeyFontStyle: @1,
            ANIKeyShrinkText: @YES,
            ANIKeyBlurStrength: @14.0,
            ANIKeyModernize: @NO,

            ANIKeyBounciness: @0.6,
            ANIKeyAnimationSpeed: @1.0,
            ANIKeyStretchiness: @1.0,
            ANIKeyHaptics: @YES,
            ANIKeyMorphNotch: @YES,
            ANIKeySizeBasedSpeed: @YES,

            ANIKeyNotchPeek: @YES,
            ANIKeyHoldGesture: @YES,
            ANIKeyTapWaveform: @YES,
            ANIKeySwipeUpDismiss: @YES,
            ANIKeyTapOpensApp: @NO,

            ANIKeyNotchWidthOffset: @0.0,
            ANIKeyNotchHeightOffset: @0.0,
            ANIKeyNotchRoundness: @1.0,
            ANIKeyVirtualNotch: @NO,
            ANIKeyVirtualNotchIdle: @NO,
            ANIKeyLandscapeStyle: @1,

            ANIKeyLiveActivities: @YES,
            ANIKeyLiveMinimized: @YES,
            ANIKeyLiveNativeRender: @NO,
            ANIKeyLiveShowIcon: @YES,
            ANIKeyLiveMaxActivities: @1,

            ANIKeyMedia: @YES,
            ANIKeyMediaGlow: @YES,
            ANIKeyMediaTitle: @YES,
            // 默认暂停/停止即收起音乐卡、释放刘海，避免“音乐关了岛还常驻”；
            // 需要暂停时仍保留卡片的用户可在面板手动打开“暂停时保留卡片”。
            ANIKeyPausedMedia: @NO,
            ANIKeyCalls: @YES,
            ANIKeyExpandIncomingCalls: @YES,
            ANIKeyCallTimeLeading: @YES,
            ANIKeyHideCallBanner: @NO,
            ANIKeyMissedCalls: @YES,
            ANIKeyVolumeSystem: @YES,
            ANIKeyTimer: @YES,
            ANIKeyRecording: @YES,
            ANIKeyHideRecordingPill: @NO,
            ANIKeySensorDot: @YES,
            ANIKeyMirroring: @YES,
            ANIKeyFlashlight: @YES,
            ANIKeyFlashlightBeam: @YES,
            ANIKeyFlashlightModern: @YES,
            ANIKeyFlashlightLiveColour: @YES,
            ANIKeyAppInstalls: @YES,

            ANIKeyCharging: @YES,
            ANIKeyBattery: @YES,
            ANIKeyLowPower: @YES,
            ANIKeyRinger: @YES,
            ANIKeyReplaceRingerHUD: @NO,
            ANIKeyBluetooth: @YES,
            ANIKeyWiFi: @YES,
            ANIKeyAirplane: @YES,
            ANIKeyHotspot: @YES,
            ANIKeyFocus: @YES,
            ANIKeyScreenshot: @YES,
            ANIKeyRotationLock: @YES,
            ANIKeyUnlock: @YES,
            ANIKeyUnlockRealOnly: @YES,
            ANIKeyBiometrics: @YES,
            ANIKeyGreeting: @YES,
            ANIKeyGreetingEveryUnlock: @NO,
            ANIKeySpecialDays: @YES,
            ANIKeyUpdateAlerts: @NO,

            ANIKeyExpAlertNotch: @NO,
            ANIKeyExpClipboard: @NO,
            ANIKeyExpClearStatusBar: @NO,
            ANIKeyExpNotifNotch: @NO,
            ANIKeyExpOneSide: @NO,
            ANIKeyExpShazam: @NO,
        };
    });
    return defaults;
}

@implementation AxsNotchIslandKeys

+ (BOOL)boolForKey:(NSString *)key {
    id value = [[AxsNotchIslandConfig axs_notchisland_shared] axs_notchisland_valueForKey:key
                                                                            defaultValue:AxsNotchIslandDefaults()[key]];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : [AxsNotchIslandDefaults()[key] boolValue];
}

+ (double)doubleForKey:(NSString *)key {
    id value = [[AxsNotchIslandConfig axs_notchisland_shared] axs_notchisland_valueForKey:key
                                                                            defaultValue:AxsNotchIslandDefaults()[key]];
    return [value isKindOfClass:[NSNumber class]] ? [value doubleValue] : [AxsNotchIslandDefaults()[key] doubleValue];
}

+ (NSInteger)integerForKey:(NSString *)key {
    return (NSInteger)[self doubleForKey:key];
}

+ (NSString *)stringForKey:(NSString *)key {
    id value = [[AxsNotchIslandConfig axs_notchisland_shared] axs_notchisland_valueForKey:key
                                                                            defaultValue:AxsNotchIslandDefaults()[key]];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

@end
