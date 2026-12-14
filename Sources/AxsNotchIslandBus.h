#pragma once

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =============================================================================
//  AxsNotchIslandBus.h — 卡片模型 + 模块协议 + 事件聚合总线
//
//  每个系统事件模块（音乐/通话/实时活动/音量/…）实现 AxsNotchIslandModule，
//  把当前状态封装成 AxsNotchIslandCard 上报给 Bus；Bus 按优先级/时间决定
//  当前展示哪张卡，并在主线程通知窗口刷新。瞬时事件（截图/充电/蓝牙…）
//  进入临时队列，超时自动消失，随后回到持久卡片。
// =============================================================================

typedef NS_ENUM(NSInteger, ANICardKind) {
    ANICardKindUnknown = 0,
    ANICardKindLiveActivity,
    ANICardKindMedia,
    ANICardKindCall,
    ANICardKindVolume,
    ANICardKindTimer,
    ANICardKindRecording,
    ANICardKindSensor,
    ANICardKindMirror,
    ANICardKindFlashlight,
    ANICardKindInstall,
    ANICardKindPower,
    ANICardKindRinger,
    ANICardKindBluetooth,
    ANICardKindWiFi,
    ANICardKindAirplane,
    ANICardKindHotspot,
    ANICardKindFocus,
    ANICardKindScreenshot,
    ANICardKindRotation,
    ANICardKindUnlock,
    ANICardKindBiometric,
    ANICardKindGreeting,
    ANICardKindSpecialDay,
    ANICardKindUpdate,
    ANICardKindAlert,
    ANICardKindClipboard,
    ANICardKindShazam,
};

@interface AxsNotchIslandCard : NSObject

@property (nonatomic, assign) ANICardKind kind;
@property (nonatomic, copy) NSString *identifier;     // 模块内唯一，用于更新/关闭
@property (nonatomic, copy) NSString *moduleID;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, strong) UIImage *iconImage;       // 自绘图标（优先）
@property (nonatomic, copy) NSString *iconBundleID;    // 或按 bundleID 动态取图标
@property (nonatomic, assign) CGFloat progress;        // 0..1；NaN 表示无进度
@property (nonatomic, copy) NSString *progressText;
@property (nonatomic, assign) BOOL persistent;          // YES=持续到 clear；NO=瞬时
@property (nonatomic, assign) NSTimeInterval transientDuration; // 瞬时卡展示秒数
@property (nonatomic, assign) NSInteger priority;      // 越大越优先
@property (nonatomic, copy) NSString *actionBundleID; // 点按跳转来源 App
@property (nonatomic, strong) UIViewController *nativeHost; // 实时活动原生 host（可选）
@property (nonatomic, assign) BOOL wantsExpanded;      // 建议展开
@property (nonatomic, strong) NSDate *timestamp;
@property (nonatomic, strong) NSDictionary *userInfo;

// 音乐卡专用：封面（优先于 iconBundleID 取图标）、播放状态、是否显示控制按钮。
@property (nonatomic, strong) UIImage *artworkImage;
@property (nonatomic, assign) BOOL isPlaying;
@property (nonatomic, assign) BOOL showMediaControls;
@property (nonatomic, assign) NSTimeInterval elapsed;   // 已播放秒数
@property (nonatomic, assign) NSTimeInterval duration;   // 总时长秒数

+ (instancetype)cardWithKind:(ANICardKind)kind moduleID:(NSString *)moduleID identifier:(NSString *)identifier;

@end

// 音乐控制命令（对齐 MRMediaRemoteSendCommand 的命令枚举）。
typedef NS_ENUM(NSInteger, ANIMediaCommand) {
    ANIMediaCommandPlayPause = 2,
    ANIMediaCommandNextTrack = 4,
    ANIMediaCommandPreviousTrack = 3,
};

@protocol AxsNotchIslandModule <NSObject>
- (NSString *)ani_moduleIdentifier;
- (NSString *)ani_moduleTitle;
- (BOOL)ani_isEnabled;
- (void)ani_start;
- (void)ani_stop;
@optional
- (AxsNotchIslandCard *)ani_currentCard;
- (void)ani_handleCardTap:(AxsNotchIslandCard *)card;
- (void)ani_handleMediaCommand:(ANIMediaCommand)command card:(AxsNotchIslandCard *)card;
- (void)ani_configurationDidChange;
- (UIViewController *)ani_nativeHostForCard:(AxsNotchIslandCard *)card;
@end

@protocol AxsNotchIslandBusDelegate <NSObject>
- (void)ani_busDidUpdateActiveCard:(AxsNotchIslandCard *)card;
- (void)ani_busDidRequestExpand:(BOOL)expand;
@end

@interface AxsNotchIslandBus : NSObject

@property (nonatomic, weak) id<AxsNotchIslandBusDelegate> delegate;
@property (nonatomic, strong, readonly) AxsNotchIslandCard *activeCard;
@property (nonatomic, strong, readonly) NSArray<AxsNotchIslandCard *> *persistentCards;

+ (instancetype)sharedBus;

- (void)ani_registerModule:(id<AxsNotchIslandModule>)module;
- (NSArray<id<AxsNotchIslandModule>> *)ani_modules;

// 模块上报/更新一张卡（同 moduleID+identifier 覆盖）。
- (void)ani_publishCard:(AxsNotchIslandCard *)card;
// 模块清除自己的卡（identifier 为 nil 时清除该模块全部卡）。
- (void)ani_clearCardForModule:(NSString *)moduleID identifier:(NSString *)identifier;
- (void)ani_clearAllForModule:(NSString *)moduleID;

// 瞬时事件快捷方法（自动超时）。
- (void)ani_presentTransientCard:(AxsNotchIslandCard *)card duration:(NSTimeInterval)duration;

// 配置变更时通知所有模块。
- (void)ani_notifyConfigurationChanged;

// 点按当前卡：交给对应模块处理（跳转/播放等）。
- (void)ani_handleTapOnActiveCard;

// 音乐卡控制按钮（上一首/播放暂停/下一首）：转发给当前卡所属模块。
- (void)ani_handleMediaCommand:(ANIMediaCommand)command;

@end
