THEOS ?= $(HOME)/theos

TARGET := iphone:clang:9.3:9.0
ARCHS = arm64

THEOS_PACKAGE_SCHEME = rootless

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TopCenters

TopCenters_FILES = Tweak.x
TopCenters_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable
TopCenters_FRAMEWORKS = UIKit Foundation
TopCenters_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk