#pragma once

#import <Foundation/Foundation.h>
#import "AxsNotchIslandBus.h"

// 其余系统事件模块的工厂：音量/计时/录屏/指示灯/镜像/手电/下载/充电/铃声/
// 蓝牙/WiFi/飞行/热点/专注/截图/旋转锁/解锁/FaceID/问候/更新。
// 具体类定义在 .m，Controller 只需注册 +allModules。
@interface AxsNotchIslandEventModules : NSObject

+ (NSArray<id<AxsNotchIslandModule>> *)allModules;

@end
