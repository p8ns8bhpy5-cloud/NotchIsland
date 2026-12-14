#pragma once

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// =============================================================================
//  AxsNotchIslandPrivate.h — 仅在目标 iOS17 上确认存在的私有接口（弱声明）
//
//  原则：
//   1) 不 #import 任何私有框架头、不在 Makefile 链接私有框架；
//   2) 类一律 NSClassFromString 动态获取，方法用协议/objc_msgSend 调用；
//   3) 所有调用点先 respondsToSelector / 类存在性判断，iOS15/16 缺失时优雅降级。
//  这里的协议只用于让编译器检查方法签名，不产生任何链接依赖。
// =============================================================================

#pragma mark - ActivityKit（ACActivityCenter 等）

@protocol ANIACActivityCenter <NSObject>
- (id)observeDescriptorsWithHandler:(void (^)(NSArray *descriptors))handler;
- (id)observeContentUpdatesWithHandler:(void (^)(id update))handler;
- (BOOL)areActivitiesEnabled;
- (BOOL)isActivityActive:(id)activityId;
- (void)endActivity:(id)activityId;
@end

@protocol ANIACActivityDescriptor <NSObject>
- (NSString *)activityIdentifier;
- (NSString *)platterTargetBundleIdentifier;
- (NSDate *)createdDate;
- (long long)contentType;
- (BOOL)isEphemeral;
- (NSData *)descriptorData;
@end

@protocol ANIACActivityContentUpdate <NSObject>
- (NSString *)identifier;
- (long long)state;                 // 2 = dismissed
- (id)descriptor;
- (id)content;
@end

#pragma mark - ActivityUIServices（系统原生活动宿主渲染）

// sceneType：0=锁屏列表项 1=banner 2=StandBy 3=StandBy compact 7=全屏
typedef NS_ENUM(NSInteger, ANIActivitySceneType) {
    ANIActivitySceneLockScreenList = 0,
    ANIActivitySceneBanner = 1,
    ANIActivitySceneStandBy = 2,
    ANIActivitySceneStandByCompact = 3,
    ANIActivitySceneFullScreen = 7,
};

// presentationMode：1=live（否则 scene 后台不渲染）；visibility：2=可见
typedef NS_ENUM(NSInteger, ANIHostPresentationMode) {
    ANIHostPresentationModeNone = 0,
    ANIHostPresentationModeLive = 1,
};
typedef NS_ENUM(NSInteger, ANIHostVisibility) {
    ANIHostVisibilityHidden = 0,
    ANIHostVisibilityVisible = 2,
};

@protocol ANIACUISActivityHostViewController <NSObject>
- (void)setPresentationMode:(NSInteger)mode;
- (void)setVisibility:(NSInteger)visibility;
- (void)ensureContent:(NSTimeInterval)timeout
                queue:(dispatch_queue_t)queue
           completion:(void (^)(NSError *error))completion;
- (void)setShouldShareTouchesWithHost:(BOOL)share;
- (void)invalidate;
- (void)setDelegate:(id)delegate;
- (id)delegate;
- (void)setActivitySceneDescriptor:(id)descriptor;
@end

@protocol ANIACUISActivityItemMetricsRequest <NSObject>
- (instancetype)initWithWidth:(id)width height:(id)height cornerRadius:(CGFloat)cornerRadius;
- (instancetype)initWithWidth:(id)width
                       height:(id)height
                 cornerRadius:(CGFloat)cornerRadius
                   edgeInsets:(UIEdgeInsets)edgeInsets
                  clipMargin:(CGFloat)clipMargin
                  scaleFactor:(CGFloat)scaleFactor;
@end

@protocol ANIACUISSizeDimensionRequest <NSObject>
+ (instancetype)fixed:(CGFloat)value;
- (instancetype)initWithMinimum:(CGFloat)minimum maximum:(CGFloat)maximum;
@end

@protocol ANIACUISActivityMetricsRequest <NSObject>
- (instancetype)initWithLockScreenMetrics:(id)lockScreenMetrics;
@end

#pragma mark - SpringBoard 活动体系（SBActivityManager / Item / Observer / VC）

@protocol ANISBActivityManager <NSObject>
- (void)addObserver:(id)observer;
- (void)removeObserver:(id)observer;
- (NSDictionary *)itemByActivityIdentifier;
- (NSArray *)activities;
- (void)startObservingActivityUpdates;
@end

@protocol ANISBActivityItem <NSObject>
- (NSString *)identifier;
- (id)descriptor;
- (id)contentUpdate;
- (double)relevanceScore;
@end

@protocol ANISBActivityObserver <NSObject>
@optional
- (void)activityDidStart:(id)item;
- (void)activityDidUpdate:(id)item;
- (void)activityDidEnd:(id)item;
@end

@protocol ANISBActivityViewController <NSObject>
- (instancetype)initWithActivityItem:(id)item sceneType:(NSInteger)sceneType payloadID:(id)payloadID;
- (void)setPresentationMode:(NSInteger)mode;
- (void)setVisibility:(NSInteger)visibility;
- (void)ensureContent:(NSTimeInterval)timeout queue:(dispatch_queue_t)queue completion:(void (^)(NSError *error))completion;
- (CGSize)preferredActivityContentSize;
@end

#pragma mark - 其它 SpringBoard 私有控制器（仅在需要发消息时动态取用）

// 手电
@protocol ANISBUIFlashlightController <NSObject>
+ (instancetype)sharedInstance;
- (BOOL)flashlightAvailable;
- (BOOL)flashlightEnabled;
- (void)setFlashlightEnabled:(BOOL)enabled;
- (void)setFlashlightLevel:(CGFloat)level;
@end

// 音量
@protocol ANISBVolumeControl <NSObject>
+ (instancetype)sharedInstance;
- (float)volume;
- (void)setVolume:(float)volume;
@end

// 旋转锁
@protocol ANISBOrientationLockManager <NSObject>
+ (instancetype)sharedInstance;
- (BOOL)isOrientationLockEnabled;
@end

// 生物识别
@protocol ANISBUIBiometricResource <NSObject>
+ (instancetype)sharedInstance;
- (BOOL)isFaceIDAvailable;
- (BOOL)isTouchIDAvailable;
@end

// WiFi
@protocol ANISBWiFiManager <NSObject>
+ (instancetype)sharedInstance;
- (BOOL)isWiFiEnabled;
- (NSString *)currentNetworkName;
@end
