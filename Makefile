DEBUG = 0
FINALPACKAGE = 1

ARCHS = arm64 arm64e

# 与 PreferenceBundle 共享 SDK / 部署目标
include AxsNotchIslandBuild.mk
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AxsNotchIsland
AxsNotchIsland_FILES = $(wildcard Sources/*.m)
AxsNotchIsland_CFLAGS = -fobjc-arc -I./Headers -I./Sources \
    -Wno-unused-variable -Wno-unused-function -Wno-unused-const-variable \
    -Wno-unused-parameter -Wno-deprecated-declarations \
    -Wno-nullability-completeness -Wno-nullability-completeness-on-arrays \
    -Wno-unguarded-availability-new -Wno-objc-method-access
AxsNotchIsland_FRAMEWORKS = UIKit Foundation CoreFoundation CoreGraphics QuartzCore CoreHaptics AVFoundation ImageIO

# NathanLR + ElleKit 进程内只有 libellekit，没有 CydiaSubstrate.framework。
# 全部私有类/方法运行时动态解析（NSClassFromString / objc_msgSend / dlsym），
# 不引用 MSHookMessageEx、不链接 CydiaSubstrate；-undefined dynamic_lookup 让
# 个别私有 C 符号（如 MediaRemote）在运行时由已加载镜像解析。
AxsNotchIsland_LDFLAGS = -undefined dynamic_lookup

include $(THEOS_MAKE_PATH)/tweak.mk

# 设置面板
SUBPROJECTS += AxsNotchIslandPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
