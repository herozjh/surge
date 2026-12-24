export PACKAGE_VERSION := 0.1.129
ARCHS := arm64 arm64e
TARGET := iphone:clang:16.5:15.0
TARGET_CC = /workspace/theos/clang21/ios-clang
TARGET_CXX = /workspace/theos/clang21/ios-clang++
TARGET_LD = /workspace/theos/toolchain/linux/iphone/bin/clang++
INSTALL_TARGET_PROCESSES := wework
include $(THEOS)/makefiles/common.mk
TWEAK_NAME := WWTabBar
WWTabBar_FILES = Tweak.x
WWTabBar_CFLAGS = -fobjc-arc
WWTabBar_FRAMEWORKS = UIKit WebKit
include $(THEOS_MAKE_PATH)/tweak.mk
