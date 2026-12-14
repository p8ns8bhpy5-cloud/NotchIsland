#pragma once

#import <UIKit/UIKit.h>

@class AxsNotchIslandIslandView;

// 透明根控制器：承载刘海 IslandView，并作为实时活动原生 host VC 的 parent。
@interface AxsNotchIslandRootViewController : UIViewController
@property (nonatomic, strong, readonly) AxsNotchIslandIslandView *islandView;
@end

// 刘海岛独立窗口：高层级、不成为 key window（不抢键盘）、空白区域触摸穿透。
@interface AxsNotchIslandWindow : UIWindow

@property (nonatomic, strong, readonly) AxsNotchIslandRootViewController *rootController;

- (instancetype)initWithWindowScene:(UIWindowScene *)windowScene;
- (void)ani_install;
- (void)ani_reloadPreferences;

// 当前前台/可用的 UIWindowScene（SpringBoard 进程内遍历 connectedScenes）。
+ (nullable UIWindowScene *)ani_activeWindowScene;

@end
