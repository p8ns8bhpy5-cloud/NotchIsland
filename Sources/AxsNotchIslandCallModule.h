#pragma once

#import "AxsNotchIslandModuleBase.h"

// 通话模块：TUCallCenter 私有 API 动态监听（来电/通话中/保持/静音/未接）。
@interface AxsNotchIslandCallModule : AxsNotchIslandModuleBase

+ (instancetype)sharedModule;

@end
