#pragma once

#import <Foundation/Foundation.h>

// 插件装配控制器（单例）：由 %ctor 延迟到 SpringBoard 启动完成后调用一次。
@interface AxsNotchIslandController : NSObject

+ (instancetype)sharedController;
+ (void)axs_notchisland_install;

@end
