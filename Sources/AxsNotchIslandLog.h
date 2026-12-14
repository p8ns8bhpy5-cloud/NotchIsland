#pragma once

#import <Foundation/Foundation.h>

// =============================================================================
//  AxsNotchIslandLog.h — 文件日志 + 调试开关
//
//  重要：axs_notchisland_debugLogEnabled 的【定义】在 AxsNotchIslandLog.m。
//  历史版本只在 Common.h 写了 extern 声明却没有任何 .m 定义，配合 Makefile 的
//  -undefined dynamic_lookup，链接期不报错，但运行时该 GOT 指针为 non-lazy
//  flat-namespace 绑定，dyld 加载 dylib 时解析不到符号会直接导致镜像加载失败
//  （插件完全不注入、无任何日志）。务必保留 .m 中的定义。
// =============================================================================

// 详细日志开关（面板 debugLog）。定义见 .m，默认 NO。
extern BOOL axs_notchisland_debugLogEnabled;

// 写一条日志：always=YES 时不受 debugLog 开关控制（启动头/致命错误等关键信息）。
// 同时输出到 NSLog（Console 过滤 [NotchIsland]）与文件。
void axs_notchisland_log(BOOL always, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);

// 当前实际使用的日志文件绝对路径（多候选路径兜底后），供面板 Filza 直达/分享/复制。
NSString *axs_notchisland_logFilePath(void);

// 在 dylib constructor 最早期调用：写“镜像已加载”启动头并记录环境，
// 仅凭日志文件是否生成即可判断 dylib 是否被注入/加载成功。
void axs_notchisland_logBootHeader(void);

// 清空日志文件（面板按钮用）。返回是否成功。
BOOL axs_notchisland_clearLogFile(void);
