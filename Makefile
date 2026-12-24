TARGET = iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = Preferences

include $(THEOS)/makefiles/common.mk
TWEAK_NAME = AirPodsSettings
AirPodsSettings_FILES = Tweak.x APSDetailController.m APSDiagnostics.m APSModernController.m
AirPodsSettings_CFLAGS = -fobjc-arc
AirPodsSettings_FRAMEWORKS = UIKit MediaPlayer AVFoundation
AirPodsSettings_PRIVATE_FRAMEWORKS = Preferences
include $(THEOS_MAKE_PATH)/tweak.mk
