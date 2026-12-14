#pragma once

#import <Foundation/Foundation.h>

// =============================================================================
//  AxsNotchIslandKeys.h — 全部偏好键与默认值的唯一事实来源
//
//  面板 plist、AxsNotchIslandConfig、各 Module 都从这里取键名/缺省值，
//  避免拼写漂移。面板 plist 内的 <default> 必须与本文件 defaults 保持一致。
//  偏好域：com.axs.notchisland（单写入方为 PreferenceBundle）。
// =============================================================================

// 总开关 / 诊断
extern NSString *const ANIKeyEnabled;
extern NSString *const ANIKeyDebugLog;

// 通用行为
extern NSString *const ANIKeyHideWhenAppActive;
extern NSString *const ANIKeyHideFromCapture;
extern NSString *const ANIKeyFadeStatusBar;
extern NSString *const ANIKeyAutoCollapseDelay;
extern NSString *const ANIKeyMinimizeDelay;

// 外观
extern NSString *const ANIKeyCompactStyle;       // 0=下拉 1=两侧 2=自动
extern NSString *const ANIKeyHighlight;
extern NSString *const ANIKeyHighlightOpacity;
extern NSString *const ANIKeyRoundness;
extern NSString *const ANIKeySidesWidth;
extern NSString *const ANIKeyChinHeight;
extern NSString *const ANIKeyExpandedMargin;
extern NSString *const ANIKeyFontStyle;          // 0=SF 1=Rounded 2=Serif
extern NSString *const ANIKeyShrinkText;
extern NSString *const ANIKeyBlurStrength;
extern NSString *const ANIKeyModernize;

// 动效
extern NSString *const ANIKeyBounciness;
extern NSString *const ANIKeyAnimationSpeed;
extern NSString *const ANIKeyStretchiness;
extern NSString *const ANIKeyHaptics;
extern NSString *const ANIKeyMorphNotch;
extern NSString *const ANIKeySizeBasedSpeed;

// 手势
extern NSString *const ANIKeyNotchPeek;
extern NSString *const ANIKeyHoldGesture;
extern NSString *const ANIKeyTapWaveform;
extern NSString *const ANIKeySwipeUpDismiss;
extern NSString *const ANIKeyTapOpensApp;

// 刘海校准
extern NSString *const ANIKeyNotchWidthOffset;
extern NSString *const ANIKeyNotchHeightOffset;
extern NSString *const ANIKeyNotchRoundness;
extern NSString *const ANIKeyVirtualNotch;
extern NSString *const ANIKeyVirtualNotchIdle;
extern NSString *const ANIKeyLandscapeStyle;

// 实时活动（核心）
extern NSString *const ANIKeyLiveActivities;
extern NSString *const ANIKeyLiveMinimized;
extern NSString *const ANIKeyLiveNativeRender;
extern NSString *const ANIKeyLiveShowIcon;
extern NSString *const ANIKeyLiveMaxActivities;

// Activities 模块开关
extern NSString *const ANIKeyMedia;
extern NSString *const ANIKeyMediaGlow;
extern NSString *const ANIKeyMediaTitle;
extern NSString *const ANIKeyPausedMedia;
extern NSString *const ANIKeyCalls;
extern NSString *const ANIKeyExpandIncomingCalls;
extern NSString *const ANIKeyCallTimeLeading;
extern NSString *const ANIKeyHideCallBanner;
extern NSString *const ANIKeyMissedCalls;
extern NSString *const ANIKeyVolumeSystem;
extern NSString *const ANIKeyTimer;
extern NSString *const ANIKeyRecording;
extern NSString *const ANIKeyHideRecordingPill;
extern NSString *const ANIKeySensorDot;
extern NSString *const ANIKeyMirroring;
extern NSString *const ANIKeyFlashlight;
extern NSString *const ANIKeyFlashlightBeam;
extern NSString *const ANIKeyFlashlightModern;
extern NSString *const ANIKeyFlashlightLiveColour;
extern NSString *const ANIKeyAppInstalls;

// Notices 系统事件开关
extern NSString *const ANIKeyCharging;
extern NSString *const ANIKeyBattery;
extern NSString *const ANIKeyLowPower;
extern NSString *const ANIKeyRinger;
extern NSString *const ANIKeyReplaceRingerHUD;
extern NSString *const ANIKeyBluetooth;
extern NSString *const ANIKeyWiFi;
extern NSString *const ANIKeyAirplane;
extern NSString *const ANIKeyHotspot;
extern NSString *const ANIKeyFocus;
extern NSString *const ANIKeyScreenshot;
extern NSString *const ANIKeyRotationLock;
extern NSString *const ANIKeyUnlock;
extern NSString *const ANIKeyUnlockRealOnly;
extern NSString *const ANIKeyBiometrics;
extern NSString *const ANIKeyGreeting;
extern NSString *const ANIKeyGreetingEveryUnlock;
extern NSString *const ANIKeySpecialDays;
extern NSString *const ANIKeyUpdateAlerts;

// 实验区
extern NSString *const ANIKeyExpAlertNotch;
extern NSString *const ANIKeyExpClipboard;
extern NSString *const ANIKeyExpClearStatusBar;
extern NSString *const ANIKeyExpNotifNotch;
extern NSString *const ANIKeyExpOneSide;
extern NSString *const ANIKeyExpShazam;

// 集中默认值（缺键回退）。面板 plist 的 default 必须与此一致。
extern NSDictionary<NSString *, id> *AxsNotchIslandDefaults(void);

// 便捷读取（内部走 Config 快照，缺键用 AxsNotchIslandDefaults）。
@interface AxsNotchIslandKeys : NSObject
+ (BOOL)boolForKey:(NSString *)key;
+ (double)doubleForKey:(NSString *)key;
+ (NSInteger)integerForKey:(NSString *)key;
+ (NSString *)stringForKey:(NSString *)key;
@end
