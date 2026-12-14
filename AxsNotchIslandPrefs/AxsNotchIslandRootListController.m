#import "AxsNotchIslandRootListController.h"
#import "AxsNotchIslandPreferences.h"
#import "AxsNotchIslandLog.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import "AxsNotchIslandSliderCell.h"

// 与 Tweak 侧 AxsNotchIslandConfig.m 保持一致的配置变更通知。
static NSString *const kANIConfigChangedNotification = @"com.axs.notchisland.preferences-changed";
// 与 UpdateModule 监听的检查更新 Darwin 通知一致。
static NSString *const kANICheckUpdateNotification = @"com.axs.notchisland.checkUpdate";
// 与 Controller 监听的“显示测试卡片”Darwin 通知一致。
static NSString *const kANITestCardNotification = @"com.axs.notchisland.testCard";
// 重置校准涉及的三个键（默认值以面板 plist 中各 specifier 的 default 为准）。
static NSArray<NSString *> *kANICalibrationKeys(void) {
    return @[@"notchWidthOffset", @"notchHeightOffset", @"notchRoundness"];
}

@interface AxsNotchIslandRootListController () <AxsNotchIslandSliderCellHandler>
@end

@implementation AxsNotchIslandRootListController

- (NSMutableArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *items = [[self loadSpecifiersFromPlistName:@"AxsNotchIslandRoot"
                                                           target:self] mutableCopy];
        [items addObject:[PSSpecifier preferenceSpecifierNamed:@"关于我们" target:self
                     set:nil get:nil detail:nil cell:PSGroupCell edit:nil]];
        [self axs_notchisland_addButton:@"Sileo 越狱源" action:@selector(axs_notchisland_openRepository:) to:items];
        [self axs_notchisland_addButton:@"TG分享频道" action:@selector(axs_notchisland_openTelegram:) to:items];
        [self axs_notchisland_addButton:@"QQ交流群组" action:@selector(axs_notchisland_openQQ:) to:items];
        _specifiers = items;
    }
    return _specifiers;
}

- (void)axs_notchisland_addButton:(NSString *)title action:(SEL)action to:(NSMutableArray *)items {
    PSSpecifier *item = [PSSpecifier preferenceSpecifierNamed:title target:self
                          set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
    item.buttonAction = action;
    [items addObject:item];
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return nil;
    return axs_notchisland_readPreferences()[key] ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (key.length == 0) return;
    NSError *error = nil;
    if (!axs_notchisland_writePreference(key, value, &error)) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"设置未保存"
            message:error.localizedDescription ?: @"请检查配置文件路径和写入权限。"
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        [self reloadSpecifiers];
    }
}

- (void)axs_notchisland_openURL:(NSURL *)url fallback:(NSURL *)fallback {
    if (!url) return;
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
        if (success) return;
        if (fallback) {
            [self axs_notchisland_openURL:fallback fallback:nil];
        } else {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法打开链接"
                message:@"请确认已安装对应应用。" preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        }
    }];
}

- (void)axs_notchisland_openRepository:(id)sender {
    NSString *source = @"https://axs66.github.io/pro";
    // Encode the entire URL as a path component, including its own delimiters.
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
                              @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    NSString *encoded = [source stringByAddingPercentEncodingWithAllowedCharacters:allowed];
    NSURL *primary = [NSURL URLWithString:[@"sileo://source/" stringByAppendingString:encoded]];
    [self axs_notchisland_openURL:primary fallback:[NSURL URLWithString:source]];
}

- (void)axs_notchisland_openTelegram:(id)sender {
    [self axs_notchisland_openURL:[NSURL URLWithString:@"tg://resolve?domain=wxfx8"]
                   fallback:[NSURL URLWithString:@"https://t.me/wxfx8"]];
}

- (void)axs_notchisland_openQQ:(id)sender {
    [self axs_notchisland_openURL:[NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=678055716&card_type=group&source=qrcode"] fallback:nil];
}

#pragma mark - 面板按钮 action（plist 中 PSButtonCell 的 action）

- (void)axs_notchisland_resetNotchCalibration:(id)sender {
    // 只重置三个校准键到面板 plist 中声明的 default，其余设置不动；
    // 默认值单一来源是面板 plist，避免 PreferenceBundle 链接 Tweak 内部实现。
    NSSet<NSString *> *resetKeys = [NSSet setWithArray:kANICalibrationKeys()];
    for (PSSpecifier *spec in self.specifiers) {
        NSString *key = [spec propertyForKey:@"key"];
        if (key.length == 0 || ![resetKeys containsObject:key]) continue;
        id value = [spec propertyForKey:@"default"];
        if (value == nil) value = @0;
        NSError *error = nil;
        if (!axs_notchisland_writePreference(key, value, &error)) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重置失败"
                message:error.localizedDescription ?: @"写入配置文件失败。"
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
    }
    [self reloadSpecifiers];
    [self axs_notchisland_postConfigChanged];
    UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"已重置"
        message:@"刘海校准已恢复默认，回到桌面即可看到效果。"
        preferredStyle:UIAlertControllerStyleAlert];
    [ok addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ok animated:YES completion:nil];
}

- (void)axs_notchisland_checkUpdate:(id)sender {
    // 通知 SpringBoard 内的 UpdateModule 执行检查（若已启用更新提醒）。
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kANICheckUpdateNotification, NULL, NULL, YES);
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"检查更新"
        message:@"已通知插件检查更新。若开启了“更新提醒”，发现新版本时会推送到刘海。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)axs_notchisland_postConfigChanged {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kANIConfigChangedNotification, NULL, NULL, YES);
}

// 通知 SpringBoard 内的 Controller 立即在刘海弹一张测试胶囊（不依赖真实事件）。
- (void)axs_notchisland_showTestCard:(id)sender {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)kANITestCardNotification, NULL, NULL, YES);
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"测试卡片已发送"
        message:@"请回到桌面/锁屏看刘海：若出现一张“刘海灵动岛·测试”胶囊，说明插件已成功加载、窗口与渲染正常。若没有出现，请用下方“在 Filza 中打开日志”查看加载头与开关状态。"
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 诊断日志：Filza 直达 / 分享 / 复制路径 / 清空

- (NSString *)axs_notchisland_logPath {
    NSString *p = axs_notchisland_logFilePath();
    return p.length ? p : @"/var/mobile/Library/NotchIsland.log";
}

- (void)axs_notchisland_showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// 在 Filza 中直接打开日志文件；未安装 Filza 时给出手动路径并可复制。
- (void)axs_notchisland_openLogInFilza:(id)sender {
    NSString *path = [self axs_notchisland_logPath];
    // Filza URL scheme：filza://view/<绝对路径>
    NSString *encoded = [path stringByAddingPercentEncodingWithAllowedCharacters:
                         [NSCharacterSet URLPathAllowedCharacterSet]] ?: path;
    NSURL *filzaURL = [NSURL URLWithString:[@"filza://view/" stringByAppendingString:encoded]];
    [[UIApplication sharedApplication] openURL:filzaURL options:@{} completionHandler:^(BOOL success) {
        if (success) return;
        // 兜底：尝试 filza://open/
        NSURL *alt = [NSURL URLWithString:[@"filza://open/" stringByAppendingString:encoded]];
        [[UIApplication sharedApplication] openURL:alt options:@{} completionHandler:^(BOOL ok2) {
            if (ok2) return;
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"未检测到 Filza"
                message:[NSString stringWithFormat:@"请用文件管理器手动打开日志：\n%@", path]
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"复制路径" style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *a) {
                    [UIPasteboard generalPasteboard].string = path;
                }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        }];
    }];
}

// 用系统分享面板导出日志文件（AirDrop / 微信 / 邮件 / 存到文件等）。
- (void)axs_notchisland_shareLog:(id)sender {
    NSString *path = [self axs_notchisland_logPath];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        [self axs_notchisland_showAlertTitle:@"暂无日志"
            message:@"还没有生成日志。请先打开“启用刘海灵动岛”并注销 SpringBoard，再回到这里导出。"];
        return;
    }
    NSURL *fileURL = [NSURL fileURLWithPath:path];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[fileURL]
                                                                     applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.view;
    vc.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds),
                                                             CGRectGetMaxY(self.view.bounds) - 40, 1, 1);
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)axs_notchisland_copyLogPath:(id)sender {
    NSString *path = [self axs_notchisland_logPath];
    [UIPasteboard generalPasteboard].string = path;
    [self axs_notchisland_showAlertTitle:@"路径已复制"
        message:[NSString stringWithFormat:@"日志文件路径：\n%@\n\n可用 Filza 直接打开，或在电脑上通过文件管理读取。", path]];
}

- (void)axs_notchisland_clearLog:(id)sender {
    NSString *path = [self axs_notchisland_logPath];
    BOOL ok = axs_notchisland_clearLogFile();
    [self axs_notchisland_showAlertTitle:ok ? @"日志已清空" : @"清空失败"
        message:ok ? [NSString stringWithFormat:@"已清空：\n%@\n\n之后的新日志会重新写入。", path]
                   : @"无法写入日志文件，请检查文件权限或用 Filza 手动删除后重试。"];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell
    forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([PSListController instancesRespondToSelector:_cmd]) {
        [super tableView:tableView willDisplayCell:cell forRowAtIndexPath:indexPath];
    }
    if ([cell isKindOfClass:[AxsNotchIslandSliderCell class]]) {
        AxsNotchIslandSliderCell *sliderCell = (AxsNotchIslandSliderCell *)cell;
        sliderCell.handler = self;
        [sliderCell axs_notchisland_reloadState];
    }
}

- (double)axs_notchisland_sliderValueForSpecifier:(PSSpecifier *)specifier {
    id value = [self readPreferenceValue:specifier];
    return [value isKindOfClass:[NSNumber class]] ? [value doubleValue] : 0.0;
}

- (void)axs_notchisland_setSliderValue:(double)value specifier:(PSSpecifier *)specifier {
    double minimum = [[specifier propertyForKey:@"min"] doubleValue];
    double maximum = [[specifier propertyForKey:@"max"] doubleValue];
    if (!isfinite(minimum)) minimum = 0.0;
    if (!isfinite(maximum) || maximum <= minimum) maximum = minimum + 1.0;
    if (!isfinite(value)) value = minimum;
    [self setPreferenceValue:@(fmax(minimum, fmin(maximum, value))) specifier:specifier];
}

@end
