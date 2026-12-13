THEOS_DEVICE_IP = localhost
ARCHS = arm64
TARGET = iphone:clang:16.5:14.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = FFmpegNotes

FFmpegNotes_FILES = main.m AppDelegate.m RootViewController.m
FFmpegNotes_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore UniformTypeIdentifiers
FFmpegNotes_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/application.mk
