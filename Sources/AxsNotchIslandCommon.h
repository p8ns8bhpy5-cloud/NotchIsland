#pragma once

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AxsNotchIslandLog.h"

// =============================================================================
//  AxsNotchIslandCommon.h — 日志 / 进程 / 几何 / 动态解析等公共工具
//  所有自定义符号均带 axs_notchisland_ 前缀或 AxsNotchIsland 类前缀。
// =============================================================================

#pragma mark - 日志

// 详细日志开关 axs_notchisland_debugLogEnabled 的 extern 声明与文件日志函数
// 均在 AxsNotchIslandLog.h / .m（全局变量唯一定义在 .m，避免未定义符号导致
// dyld 加载失败）。宏统一走 axs_notchisland_log：同时 NSLog + 写文件。
#define ANILog(...) axs_notchisland_log(NO, __VA_ARGS__)

// 安装/致命错误等关键信息始终输出并落盘，便于真机 Console / Filza 排查。
#define ANILogAlways(...) axs_notchisland_log(YES, __VA_ARGS__)

// =============================================================================
//  崩溃熔断（crash guard）
//
//  若上一次 SpringBoard 启动后在稳定窗口内崩溃（可能由某个私有方法 hook 签名
//  错配引起），本次启动由 Main.m 置位该全局标志；EventModules 的所有私有方法
//  hook 安装前检查它，置位时一律跳过 hook（只保留不会因签名错配崩溃的
//  通知/Darwin/轮询），保证用户能正常进入系统并回传日志。
//  变量唯一定义在 AxsNotchIslandMain.m，避免 dyld 未定义符号。
// =============================================================================
extern BOOL AxsNotchIslandHooksDisabledByCrashGuard;

static inline BOOL axs_notchisland_hooksDisabled(void) {
    return AxsNotchIslandHooksDisabledByCrashGuard;
}

// =============================================================================
//  编译期总开关：是否启用 method_setImplementation 私有方法 hook。
//  v16 默认 0（关闭）。v14/v15 在 iPhone13 iOS17 NathanLR+ElleKit(arm64e) 上
//  hook 后进入安全模式，在拿到真机崩溃日志、并按 DynamicSeth 反汇编逐个核对
//  ABI 之前，先保证“零 hook 不崩”，事件全部走系统通知/Darwin/观察者/查询。
//  后续确认某个 hook 点稳定后，可在 Makefile 用 -DANI_ENABLE_RUNTIME_HOOKS=1
//  或把这里改为 1 逐个打开。
// =============================================================================
#ifndef ANI_ENABLE_RUNTIME_HOOKS
#define ANI_ENABLE_RUNTIME_HOOKS 0
#endif

#pragma mark - 进程判定

static inline NSString *axs_notchisland_processName(void) {
    const char *p = getprogname();
    if (p && *p) return [NSString stringWithUTF8String:p];
    NSString *n = [[NSProcessInfo processInfo] processName];
    return n.length ? n : @"unknown";
}

// 本插件只在 SpringBoard 进程工作（窗口、活动、系统事件都在 SB）。
static inline BOOL axs_notchisland_isSpringBoardProc(void) {
    NSString *n = axs_notchisland_processName();
    if ([n isEqualToString:@"SpringBoard"] ||
        [n isEqualToString:@"com.apple.springboard"]) {
        return YES;
    }
    return NSClassFromString(@"SpringBoard") != nil;
}

#pragma mark - 动态解析（私有类/方法全部运行时解析，不硬链私有框架）

static inline Class axs_notchisland_class(NSString *name) {
    if (name.length == 0) return Nil;
    return NSClassFromString(name);
}

static inline SEL axs_notchisland_selector(NSString *name) {
    if (name.length == 0) return NULL;
    return NSSelectorFromString(name);
}

// 安全地向对象发送无参/带参消息（对象为 nil 或不响应时返回 nil）。
static inline id axs_notchisland_perform(id obj, NSString *selName) {
    if (!obj || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

#pragma mark - 屏幕 / 刘海几何（iPhone13 刘海屏，真机可经校准偏移微调）

static inline CGRect axs_notchisland_screenBounds(void) {
    UIScreen *screen = [UIScreen mainScreen];
    return screen ? screen.bounds : CGRectMake(0, 0, 390, 844);
}

// 顶部安全区高度（刘海屏约 47pt）。
static inline CGFloat axs_notchisland_topInset(void) {
    UIWindow *keyWindow = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow) { keyWindow = w; break; }
        }
        if (keyWindow) break;
    }
    if (!keyWindow) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                if (ws.windows.count) { keyWindow = ws.windows.firstObject; break; }
            }
        }
    }
    CGFloat inset = keyWindow.safeAreaInsets.top;
    if (inset <= 0) inset = 47.0;
    return inset;
}

// 刘海黑色凹槽的估算 rect（屏幕坐标，y=0 起）。
// iPhone13/14 390 宽：刘海约 150×30；用宽度比例 0.385、高度=topInset-16 估算，
// 再叠加用户在面板里的宽/高偏移。返回值已含校准偏移。
static inline CGRect axs_notchisland_notchRect(CGFloat widthOffset, CGFloat heightOffset) {
    CGRect b = axs_notchisland_screenBounds();
    CGFloat topInset = axs_notchisland_topInset();
    CGFloat notchW = round(b.size.width * 0.385) + widthOffset;
    CGFloat notchH = (topInset - 16.0) + heightOffset;
    if (notchH < 18) notchH = 18;
    if (notchW < 90) notchW = 90;
    CGFloat x = (b.size.width - notchW) / 2.0;
    return CGRectMake(x, 0, notchW, notchH);
}

// 胶囊默认高度（紧凑卡片）。
static inline CGFloat axs_notchisland_compactHeight(void) { return 58.0; }
static inline CGFloat axs_notchisland_expandedHeight(void) { return 118.0; }

#pragma mark - 颜色

static inline UIColor *axs_notchisland_blackCapsule(void) {
    return [UIColor colorWithRed:0.02 green:0.02 blue:0.025 alpha:1.0];
}

static inline UIColor *axs_notchisland_cardBackground(void) {
    // 展开卡片用近黑深灰，配合模糊；紧凑胶囊纯黑。
    return [UIColor colorWithRed:0.075 green:0.075 blue:0.085 alpha:0.96];
}

static inline UIColor *axs_notchisland_accent(void) {
    return [UIColor systemBlueColor];
}

// 十六进制颜色（如 0x1C1C1E）。
static inline UIColor *axs_notchisland_hexColor(uint32_t hex, CGFloat alpha) {
    CGFloat r = ((hex >> 16) & 0xFF) / 255.0;
    CGFloat g = ((hex >> 8) & 0xFF) / 255.0;
    CGFloat b = (hex & 0xFF) / 255.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:alpha];
}

#pragma mark - 主线程调度

static inline void axs_notchisland_on_main(dispatch_block_t block) {
    if (!block) return;
    if ([NSThread isMainThread]) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}
