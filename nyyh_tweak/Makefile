TARGET := iphone:clang:15.0:15.0
ARCHS = arm64 arm64e
TARGET_PROCESSES = MbapMPaaS

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = nyyy

nyyy_FILES = Tweak.x
nyyy_CFLAGS = -fobjc-arc
nyyy_LDFLAGS = -Wl,-segalign,4000
nyyy_FRAMEWORKS = UIKit Foundation
nyyy_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

after-package::
	@echo "=== 完成 ==="
