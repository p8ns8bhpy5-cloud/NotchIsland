#pragma once

#import "AxsNotchIslandModuleBase.h"

// 音乐 / Now Playing 模块：MediaRemote 私有 C API（dlsym 动态解析，不链接私有框架）。
@interface AxsNotchIslandMediaModule : AxsNotchIslandModuleBase

+ (instancetype)sharedModule;

@end
