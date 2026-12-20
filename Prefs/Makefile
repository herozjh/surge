TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = roothide
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = KeyKitPrefs
KeyKitPrefs_FILES = KKRootListController.m
KeyKitPrefs_FRAMEWORKS = UIKit PhotosUI
KeyKitPrefs_CFLAGS = -fobjc-arc -Ivendor/include -I.. -Wno-deprecated-declarations
KeyKitPrefs_LIBRARIES = roothide
KeyKitPrefs_LDFLAGS = -undefined dynamic_lookup
KeyKitPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/KeyKit.plist$(ECHO_END)
