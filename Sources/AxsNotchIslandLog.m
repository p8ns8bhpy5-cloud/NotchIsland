#import "AxsNotchIslandLog.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <sys/sysctl.h>
#import <sys/stat.h>

// 与 control 保持一致的基础版本（CI 包号另见 Release 名）。
static NSString *const kANILogVersion = @"1.0.0";
static const unsigned long long kANILogMaxBytes = 1024ULL * 1024ULL; // 1MB 轮转

// 全局调试开关的唯一【定义】。Common.h 仅 extern 声明。
BOOL axs_notchisland_debugLogEnabled = NO;

#pragma mark - 路径

static NSString *axs_notchisland_machineName(void) {
    size_t size = 0;
    sysctlbyname("hw.machine", NULL, &size, NULL, 0);
    if (size == 0) return @"?";
    char *buf = calloc(1, size);
    if (!buf) return @"?";
    NSString *m = @"?";
    if (sysctlbyname("hw.machine", buf, &size, NULL, 0) == 0) {
        m = [NSString stringWithCString:buf encoding:NSUTF8StringEncoding] ?: @"?";
    }
    free(buf);
    return m;
}

static NSArray<NSString *> *axs_notchisland_logCandidates(void) {
    NSString *home = NSHomeDirectory() ?: @"/var/mobile";
    NSString *tmp = NSTemporaryDirectory();
    return @[
        @"/var/mobile/Library/NotchIsland.log",
        @"/var/mobile/Media/NotchIsland.log",
        @"/var/mobile/NotchIsland.log",
        [home stringByAppendingPathComponent:@"Documents/NotchIsland.log"],
        [home stringByAppendingPathComponent:@"tmp/NotchIsland.log"],
        tmp.length ? [tmp stringByAppendingPathComponent:@"NotchIsland.log"] : @"",
    ];
}

// 选择首个“目录可建、文件可创建/可追加”的路径，结果缓存。
static NSString *axs_notchisland_resolveLogPath(void) {
    static NSString *cached = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *path in axs_notchisland_logCandidates()) {
            if (path.length == 0) continue;
            @try {
                NSString *dir = [path stringByDeletingLastPathComponent];
                [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
                if (![fm fileExistsAtPath:path]) {
                    NSError *err = nil;
                    if (![[NSData data] writeToFile:path options:NSDataWritingAtomic error:&err]) {
                        continue; // 该路径不可写，尝试下一个候选
                    }
                    chmod([path fileSystemRepresentation], 0666);
                }
                NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
                if (h) {
                    [h closeFile];
                    cached = path;
                    break;
                }
            } @catch (__unused NSException *e) {
                // 继续尝试下一个候选路径
            }
        }
        if (!cached) cached = axs_notchisland_logCandidates().firstObject;
    });
    return cached;
}

NSString *axs_notchisland_logFilePath(void) {
    return axs_notchisland_resolveLogPath();
}

#pragma mark - 写入

static NSLock *axs_notchisland_logLock(void) {
    static NSLock *lock = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ lock = [[NSLock alloc] init]; });
    return lock;
}

static void axs_notchisland_appendFile(NSString *message) {
    NSString *path = axs_notchisland_resolveLogPath();
    if (path.length == 0 || message.length == 0) return;

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.dateFormat = @"MM-dd HH:mm:ss.SSS";
    NSString *ts = [fmt stringFromDate:[NSDate date]];
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", ts, message];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return;

    NSLock *lock = axs_notchisland_logLock();
    [lock lock];
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [data writeToFile:path options:NSDataWritingAtomic error:nil];
            chmod([path fileSystemRepresentation], 0666);
        } else {
            // 每次追加都重新打开，兼容面板侧清空/截断文件与跨进程写入。
            NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
            if (h) {
                [h seekToEndOfFile];
                [h writeData:data];
                [h closeFile];
            }
        }
    } @catch (__unused NSException *e) {
        // 日志失败绝不能影响 SpringBoard 主流程。
    }
    [lock unlock];
}

void axs_notchisland_log(BOOL always, NSString *format, ...) {
    if (!format) return;
    if (!always && !axs_notchisland_debugLogEnabled) return;

    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (!message) return;

    // Console（Xcode/Console.app 过滤 [NotchIsland]）。
    NSLog(@"[NotchIsland] %@", message);
    // 文件（Filza 可直接查看）。
    axs_notchisland_appendFile(message);
}

#pragma mark - 启动头 / 轮转 / 清空

static void axs_notchisland_rotateIfNeeded(NSString *path) {
    if (path.length == 0) return;
    @try {
        NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
        unsigned long long size = [attr fileSize];
        if (size > kANILogMaxBytes) {
            NSString *old = [path stringByAppendingString:@".old"];
            NSFileManager *fm = [NSFileManager defaultManager];
            [fm removeItemAtPath:old error:nil];
            [fm moveItemAtPath:path toPath:old error:nil];
        }
    } @catch (__unused NSException *e) {}
}

void axs_notchisland_logBootHeader(void) {
    NSString *path = axs_notchisland_resolveLogPath();
    axs_notchisland_rotateIfNeeded(path);

    // 当前函数所在镜像即本 dylib 的真实加载路径（比 _dyld_get_image_name(0) 准确）。
    NSString *imagePath = @"?";
    Dl_info info;
    if (dladdr((void *)axs_notchisland_logBootHeader, &info) && info.dli_fname) {
        imagePath = [NSString stringWithUTF8String:info.dli_fname] ?: @"?";
    }

    NSString *proc = [NSProcessInfo processInfo].processName ?: @"?";
    pid_t pid = [NSProcessInfo processInfo].processIdentifier;
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"<无>";
    NSString *exe = [[NSBundle mainBundle] executablePath] ?: @"<无>";
    NSString *ios = [UIDevice currentDevice].systemVersion ?: @"?";
    NSString *machine = axs_notchisland_machineName();
    NSString *home = NSHomeDirectory() ?: @"/var/mobile";

    axs_notchisland_log(YES, @"================ 刘海灵动岛 v%@ 加载 ================", kANILogVersion);
    axs_notchisland_log(YES, @"进程=%@ PID=%d 插件镜像=%@", proc, pid, imagePath);
    axs_notchisland_log(YES, @"主Bundle id=%@ 可执行=%@", bundle, exe);
    axs_notchisland_log(YES, @"iOS=%@ 设备=%@ 沙盒Home=%@", ios, machine, home);
    axs_notchisland_log(YES, @"日志文件路径=%@", path);
}

BOOL axs_notchisland_clearLogFile(void) {
    NSString *path = axs_notchisland_resolveLogPath();
    if (path.length == 0) return NO;
    NSError *err = nil;
    BOOL ok = [@"" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (ok) chmod([path fileSystemRepresentation], 0666);
    return ok;
}
