TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = roothide
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KeyKit
KeyKit_FILES = Tweak.x
KeyKit_CFLAGS = -fobjc-arc -I. -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-unguarded-availability-new
KeyKit_LIBRARIES = roothide
KeyKit_FRAMEWORKS = UIKit JavaScriptCore AudioToolbox

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/KeyKit; chmod 0777 $(THEOS_STAGING_DIR)/Library/KeyKit$(ECHO_END)
