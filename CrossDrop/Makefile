export PACKAGE_VERSION := 0.1.91
THEOS_PACKAGE_SCHEME = roothide
ARCHS := arm64 arm64e
TARGET := iphone:clang:16.5:15.0
TARGET_CC = /workspace/theos/clang21/ios-clang
TARGET_CXX = /workspace/theos/clang21/ios-clang++
TARGET_LD = /workspace/theos/toolchain/linux/iphone/bin/clang++
INSTALL_TARGET_PROCESSES := MobileSlideShow WeChat
include $(THEOS)/makefiles/common.mk
TWEAK_NAME := DragToWeChat
DragToWeChat_FILES = Tweak.x
DragToWeChat_CFLAGS = -fobjc-arc -Wno-unused-function
DragToWeChat_FRAMEWORKS = UIKit
DragToWeChat_LIBRARIES = roothide
include $(THEOS_MAKE_PATH)/tweak.mk
SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
