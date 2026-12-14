#pragma once

#import <UIKit/UIKit.h>
#import "AxsNotchIslandBus.h"

typedef NS_ENUM(NSInteger, ANIIslandState) {
    ANIIslandStateIdle = 0,     // 贴合刘海的小胶囊
    ANIIslandStateCompact = 1,  // 紧凑卡片
    ANIIslandStateExpanded = 2, // 展开卡片
};

// 刘海岛主视图：全屏透明，仅胶囊区域接收触摸（其余穿透）。
@interface AxsNotchIslandIslandView : UIView

// 原生活动 host VC 的 parent（由 Window 的 rootViewController 注入）。
@property (nonatomic, weak) UIViewController *hostParentViewController;
@property (nonatomic, assign, readonly) ANIIslandState state;

- (void)ani_reloadPreferences;
- (void)ani_updateWithCard:(AxsNotchIslandCard *)card;
- (void)ani_setState:(ANIIslandState)state animated:(BOOL)animated;

@end
