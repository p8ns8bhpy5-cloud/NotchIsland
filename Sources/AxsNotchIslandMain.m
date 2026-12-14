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
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <sys/file.h>
#import <sys/stat.h>
#import "AxsNotchIslandController.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandLog.h"

// =============================================================================
// 进程级单例锁。
//
// 安装包同时把 dylib+filter 放到 TweakInject 与 MobileSubstrate/DynamicLibraries
// 两个目录（NathanLR/ElleKit 实际扫描 TweakInject，DynamicLibraries 作传统兼容）。
// 若注入器两个目录都扫描，同一 dylib 会在 SpringBoard 进程被加载两次，产生两个
// 刘海窗口/重复卡片。用 flock 排他锁保证只有第一个实例装配。
//
// 返回：>=0 已持锁（fd 故意不 close，进程存活期间一直持有，退出时内核自动释放）；
//       -1 锁机制不可用（调用方 fail-open，绝不能因此阻止加载）；
//       -2 已有另一镜像实例持锁（本实例为重复加载，应直接退出）。
// =============================================================================
static int axs_notchisland_acquireSingletonLock(void) {
    const char *lockPath = "/var/mobile/Library/NotchIsland.singleton.lock";
    int fd = open(lockPath, O_CREAT | O_RDWR, 0666);
    if (fd < 0) {
        return -1; // 路径/权限异常：fail-open，交给后续日志与装配逻辑。
    }
    chmod(lockPath, 0666);
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) {
        return fd; // 持有 fd，不 close。
    }
    int savedErrno = errno;
    close(fd);
    if (savedErrno == EWOULDBLOCK) {
        return -2; // 已有实例在运行。
    }
    return -1; // 其他错误同样 fail-open。
}

__attribute__((constructor))
static void axs_notchisland_entry(void) {
    @autoreleasepool {
        int lockState = axs_notchisland_acquireSingletonLock();
        if (lockState == -2) {
            // 双目录重复加载：不写启动头、不装配，避免双 window/重复卡片。
            @try {
                axs_notchisland_log(YES, @"检测到另一镜像实例已在运行（双目录重复加载），本实例跳过装配");
            } @catch (__unused NSException *e) {}
            return;
        }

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
