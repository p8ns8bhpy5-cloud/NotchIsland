#pragma once

#import <Foundation/Foundation.h>
#import "AxsNotchIslandBus.h"

// 所有系统事件模块的基类：统一开关读取、卡片上报、App 名称/跳转工具。
@interface AxsNotchIslandModuleBase : NSObject <AxsNotchIslandModule>

@property (nonatomic, copy) NSString *moduleID;
@property (nonatomic, copy) NSString *moduleTitle;
@property (nonatomic, copy) NSString *enabledKey; // 为空表示始终启用

- (void)publishCard:(AxsNotchIslandCard *)card;
- (void)clearCardIdentifier:(NSString *)identifier;
- (void)clearAllCards;

// 来源 App 显示名（LSApplicationWorkspace 私有，失败回退 bundleID 末段）。
+ (NSString *)ani_appNameForBundleID:(NSString *)bundleID;
// 打开来源 App（SpringBoard 进程内用 LSApplicationWorkspace）。
+ (BOOL)ani_openBundleID:(NSString *)bundleID;

@end
