#import "AxsNotchIslandWindow.h"
#import "AxsNotchIslandIslandView.h"
#import "AxsNotchIslandCommon.h"
#import "AxsNotchIslandKeys.h"

#pragma mark - RootViewController

@implementation AxsNotchIslandRootViewController

- (void)loadView {
    self.view = [[AxsNotchIslandIslandView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.view.backgroundColor = [UIColor clearColor];
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
}

- (AxsNotchIslandIslandView *)islandView {
    return (AxsNotchIslandIslandView *)self.view;
}

- (BOOL)prefersStatusBarHidden { return NO; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

@end

#pragma mark - Window

@interface AxsNotchIslandWindow ()
@property (nonatomic, strong) AxsNotchIslandRootViewController *rootController;
@end

@implementation AxsNotchIslandWindow

- (instancetype)initWithWindowScene:(UIWindowScene *)windowScene {
    CGRect bounds = windowScene ? windowScene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    self = [super initWithFrame:bounds];
    if (self) {
        if (windowScene) self.windowScene = windowScene;
        _rootController = [[AxsNotchIslandRootViewController alloc] init];
        self.rootViewController = _rootController;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        // 高于状态栏，盖在 SpringBoard 内容之上；真机若被系统层遮挡再上调。
        self.windowLevel = UIWindowLevelStatusBar + 2;
        self.hidden = YES;
    }
    return self;
}

// 绝不成为 key window，避免抢走键盘/系统焦点。
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeFirstResponder { return NO; }

- (void)ani_install {
    axs_notchisland_on_main(^{
        if (self.windowScene == nil) {
            UIWindowScene *scene = [self.class ani_activeWindowScene];
            if (scene) self.windowScene = scene;
        }
        self.hidden = NO;
        [self.rootController.islandView ani_reloadPreferences];
        ANILogAlways(@"window installed level=%.0f scene=%@", self.windowLevel,
                     self.windowScene ? @"ok" : @"nil");
    });
}

- (void)ani_reloadPreferences {
    axs_notchisland_on_main(^{
        [self.rootController.islandView ani_reloadPreferences];
    });
}

+ (UIWindowScene *)ani_activeWindowScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!fallback) fallback = ws;
    }
    return fallback;
}

@end
