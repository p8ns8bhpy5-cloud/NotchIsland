// =============================================================================
//  AxsNotchIslandMain.m — 刘海灵动岛入口（rootless，仅注入 SpringBoard）
//
//  本插件不 hook 任何系统方法、不引用 MSHookMessageEx、不链接 CydiaSubstrate，
//  全部私有类/方法运行时动态解析，可在 NathanLR + ElleKit 正常注入。
//
//  用 __attribute__((constructor)) 替代 Logos %ctor：本工程没有任何 %hook，
//  纯 Objective-C 即可，避免 .xm 走 Objective-C++ 工具链（部分 Linux 交叉
//  工具链的 libc++ 头与 SDK 不匹配）。constructor 在 dylib 被 dyld 加载时
//  执行，随后延迟 8 秒等 SpringBoard 启动完成再装配窗口与模块。
// =============================================================================

#import <UIKit/UIKit.h>
#import "AxsNotchIslandController.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandLog.h"

__attribute__((constructor))
static void axs_notchisland_entry(void) {
    @autoreleasepool {
        // 最早期落盘：只要 dylib 被 dyld 成功加载，就会留下“加载头”。
        // 若 Filza 里连这个文件都没有，说明 dylib 未被注入/加载（签名、路径、符号问题）。
        @try {
            axs_notchisland_logBootHeader();
        } @catch (__unused NSException *e) {}

        if (!axs_notchisland_isSpringBoardProc()) {
            axs_notchisland_log(YES, @"非 SpringBoard 进程，跳过装配（filter 应只注入 SB）");
            return;
        }
        axs_notchisland_log(YES, @"constructor 命中 SpringBoard，8 秒后装配");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @try {
                [AxsNotchIslandController axs_notchisland_install];
            } @catch (NSException *e) {
                axs_notchisland_log(YES, @"install 顶层异常: %@", e);
            }
        });
    }
}
