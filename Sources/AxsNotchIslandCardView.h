#pragma once

#import <UIKit/UIKit.h>
#import "AxsNotchIslandBus.h"

// 自绘简洁卡片（双轨渲染的“保底轨”）：图标 + 标题 + 副标题 + 进度/波形。
// 实时活动在未开启原生渲染时也用它展示。
@interface AxsNotchIslandCardView : UIView

@property (nonatomic, strong, readonly) AxsNotchIslandCard *card;

- (void)ani_configureWithCard:(AxsNotchIslandCard *)card;
- (void)ani_setExpanded:(BOOL)expanded;

@end

// 音乐/活动用的轻量跳动波形。
@interface AxsNotchIslandWaveformView : UIView
- (void)ani_setPlaying:(BOOL)playing;
@end
