#pragma once

#import "AxsNotchIslandModuleBase.h"

// 实时活动（Live Activities）模块：
//  - 数据：SpringBoard 进程内 ACActivityCenter 订阅 descriptors/contentUpdates；
//  - 渲染双轨：自绘简洁卡片（保底）+ ACUISActivityHostViewController 系统原生渲染（开关）。
@interface AxsNotchIslandLiveActivityModule : AxsNotchIslandModuleBase

+ (instancetype)sharedModule;

@end
