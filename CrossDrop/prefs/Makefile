THEOS_PACKAGE_SCHEME = roothide
TARGET := iphone:clang:16.5:15.0
TARGET_CC = /workspace/theos/clang21/ios-clang
TARGET_CXX = /workspace/theos/clang21/ios-clang++
TARGET_LD = /workspace/theos/toolchain/linux/iphone/bin/clang++
ARCHS := arm64 arm64e
include $(THEOS)/makefiles/common.mk
BUNDLE_NAME = CrossDropPrefs
CrossDropPrefs_FILES = CDRootListController.m
CrossDropPrefs_FRAMEWORKS = UIKit
CrossDropPrefs_PRIVATE_FRAMEWORKS = Preferences
CrossDropPrefs_INSTALL_PATH = /Library/PreferenceBundles
CrossDropPrefs_CFLAGS = -fobjc-arc
CrossDropPrefs_LIBRARIES = roothide
include $(THEOS_MAKE_PATH)/bundle.mk
