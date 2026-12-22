TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = roothide
# 本地 Linux 构建：用 clang-21 包装器出新 arm64e ABI（caps 0x80）；CI（macOS）上这个文件不存在，不影响
ifneq ($(wildcard /workspace/theos/clang21/ios-clang),)
TARGET_CC = /workspace/theos/clang21/ios-clang
TARGET_CXX = /workspace/theos/clang21/ios-clang++
endif
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KeyKit
KeyKit_FILES = Tweak.x
KeyKit_CFLAGS = -fobjc-arc -I. -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-unguarded-availability-new
KeyKit_LIBRARIES = roothide
KeyKit_FRAMEWORKS = UIKit JavaScriptCore AudioToolbox CoreImage

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/KeyKit; chmod 0777 $(THEOS_STAGING_DIR)/Library/KeyKit$(ECHO_END)
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/KeyKit/schemes; cp -R Resources/schemes/. $(THEOS_STAGING_DIR)/Library/KeyKit/schemes/; find $(THEOS_STAGING_DIR)/Library/KeyKit/schemes -type d -exec chmod 0755 {} +; find $(THEOS_STAGING_DIR)/Library/KeyKit/schemes -type f -exec chmod 0644 {} +$(ECHO_END)

# 设置页 plist 由 gen_root.py 生成：有 python3 就每次构建前重新生成（没有就用仓库里已提交的）
before-all::
	@if command -v python3 >/dev/null 2>&1; then python3 gen_root.py >/dev/null; fi
