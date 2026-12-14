include ../AxsNotchIslandBuild.mk
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = AxsNotchIslandPrefs
# PreferenceBundle 自包含：只编译面板自身 .m；通过 -I../Sources 引用
# AxsNotchIslandPreferences.h（inline 读写）与 Paths.h，不链接 Tweak 的
# Keys/Config 编译单元，避免两个二进制共享实现带来的 ABI/依赖耦合。
AxsNotchIslandPrefs_FILES = $(wildcard *.m)
AxsNotchIslandPrefs_CFLAGS = -fobjc-arc -I../Sources \
    -Wno-unused-variable -Wno-unused-function -Wno-unused-const-variable \
    -Wno-unused-parameter -Wno-deprecated-declarations \
    -Wno-nullability-completeness -Wno-nullability-completeness-on-arrays
AxsNotchIslandPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
AxsNotchIslandPrefs_PRIVATE_FRAMEWORKS = Preferences
AxsNotchIslandPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
