ARCHS = arm64
TARGET = iphone:clang:latest:15.0
THEOS_PACKAGE_SCHEME ?= rootless

include $(THEOS)/makefiles/common.mk

LIBRARY_NAME = F4ckingShoppingYT
F4ckingShoppingYT_FILES = Sources/Entry.mm Sources/HookRuntime.mm Sources/ShoppingHooks.mm
F4ckingShoppingYT_CFLAGS = -fobjc-arc -Wall -Wextra -Werror=return-type
F4ckingShoppingYT_CCFLAGS = -std=c++17
F4ckingShoppingYT_FRAMEWORKS = Foundation UIKit
# Build the login module only for the standalone IPA dylib.
ifeq ($(IPA_LOGIN),1)
F4ckingShoppingYT_FILES += Sources/SideloadLogin.mm
F4ckingShoppingYT_FRAMEWORKS += Security
endif
F4ckingShoppingYT_LDFLAGS = -Wl,-install_name,@rpath/F4ckingShoppingYT.dylib
F4ckingShoppingYT_INSTALL_PATH = /Library/MobileSubstrate/DynamicLibraries

include $(THEOS_MAKE_PATH)/library.mk

after-stage::
	@mkdir -p "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries"
	@cp F4ckingShoppingYT.plist "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/"
	@mkdir -p "$(THEOS_STAGING_DIR)/usr/share/doc/com.ttlongdl.f4ckingshoppingyt"
	@cp LICENSE "$(THEOS_STAGING_DIR)/usr/share/doc/com.ttlongdl.f4ckingshoppingyt/copyright"
