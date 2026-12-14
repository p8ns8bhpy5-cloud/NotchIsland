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

// 关键：全屏透明 window 必须在“胶囊之外”彻底穿透触摸。
// UIKit 默认 hitTest 在所有子视图都不命中时会回退返回 window 自身，
// 导致这个 level=StatusBar+2 的全屏 window 拦截 SpringBoard 桌面的图标点击/左右滑动。
// 这里直接把命中测试委托给 islandView：它只在胶囊实际区域返回视图，其余返回 nil，
// window 自身也返回 nil，事件即可穿透到下层 SpringBoard 桌面 window。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled) return nil;
    UIView *island = self.rootController.islandView;
    if (!island) return nil;
    UIView *hit = [island hitTest:point withEvent:event];
    return hit;
}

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
