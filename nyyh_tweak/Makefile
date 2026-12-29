TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = roothide
TARGET_PROCESSES = MbapMPaaS

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = nyyy

nyyy_FILES = Tweak.x
nyyy_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
nyyy_LDFLAGS = -Wl,-segalign,4000
nyyy_FRAMEWORKS = UIKit Foundation
nyyy_LIBRARIES = substrate roothide

include $(THEOS_MAKE_PATH)/tweak.mk

after-package::
	@echo "=== 完成 ==="
