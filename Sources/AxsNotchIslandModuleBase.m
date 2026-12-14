#import "AxsNotchIslandModuleBase.h"
#import "AxsNotchIslandKeys.h"
#import "AxsNotchIslandCommon.h"

@implementation AxsNotchIslandModuleBase

- (NSString *)ani_moduleIdentifier { return self.moduleID ?: NSStringFromClass(self.class); }
- (NSString *)ani_moduleTitle { return self.moduleTitle ?: self.moduleID ?: @"模块"; }

- (BOOL)ani_isEnabled {
    if (self.enabledKey.length == 0) return YES;
    return [AxsNotchIslandKeys boolForKey:self.enabledKey];
}

- (void)ani_start {}
- (void)ani_stop {}
- (void)ani_configurationDidChange {}

- (void)publishCard:(AxsNotchIslandCard *)card {
    if (!card) return;
    if (card.moduleID.length == 0) card.moduleID = [self ani_moduleIdentifier];
    [[AxsNotchIslandBus sharedBus] ani_publishCard:card];
}

- (void)clearCardIdentifier:(NSString *)identifier {
    [[AxsNotchIslandBus sharedBus] ani_clearCardForModule:[self ani_moduleIdentifier] identifier:identifier];
}

- (void)clearAllCards {
    [[AxsNotchIslandBus sharedBus] ani_clearAllForModule:[self ani_moduleIdentifier]];
}

+ (NSString *)ani_appNameForBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return @"实时活动";
    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        if (wsClass) {
            id workspace = ((id (*)(id, SEL))objc_msgSend)(wsClass, @selector(defaultWorkspace));
            if (workspace) {
                SEL proxySel = @selector(applicationProxyForIdentifier:);
                if ([workspace respondsToSelector:proxySel]) {
                    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(workspace, proxySel, bundleID);
                    if (proxy) {
                        SEL nameSel = @selector(localizedName);
                        if ([proxy respondsToSelector:nameSel]) {
                            NSString *name = ((NSString * (*)(id, SEL))objc_msgSend)(proxy, nameSel);
                            if (name.length) return name;
                        }
                    }
                }
            }
        }
    } @catch (__unused NSException *e) {}
    NSString *last = [bundleID componentsSeparatedByString:@"."].lastObject;
    return last.length ? last : @"实时活动";
}

+ (BOOL)ani_openBundleID:(NSString *)bundleID {
    if (bundleID.length == 0) return NO;
    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        if (!wsClass) return NO;
        id workspace = ((id (*)(id, SEL))objc_msgSend)(wsClass, @selector(defaultWorkspace));
        if (!workspace) return NO;
        SEL openSel = @selector(openApplicationWithBundleID:);
        if ([workspace respondsToSelector:openSel]) {
            BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, openSel, bundleID);
            ANILog(@"open bundle %@ -> %d", bundleID, ok);
            return ok;
        }
    } @catch (NSException *e) {
        ANILogAlways(@"openBundleID exception %@", e);
    }
    return NO;
}

@end
