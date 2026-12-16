TARGET := iphone:clang:latest:14.0
ARCHS = arm64
FINALPACKAGE = 1

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = IconChangerTS

IconChangerTS_FILES = \
	src/main.m \
	src/AppDelegate.m \
	src/Core/AppLogger.m \
	src/Core/RootHelper.m \
	src/Core/AppEnumerator.m \
	src/Core/BackupManager.m \
	src/Core/IconsCacheEngine.m \
	src/Theme/DebArchiveExtractor.m \
	src/Theme/SnowBoardThemeManager.m \
	src/UI/AppsViewController.m \
	src/UI/ThemesViewController.m \
	src/UI/ToolsViewController.m \
	third_party/zstd/zstddeclib.c

IconChangerTS_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore PhotosUI UniformTypeIdentifiers
IconChangerTS_LIBRARIES = z bz2 compression
IconChangerTS_CFLAGS = -O2 -Ithird_party/zstd -DZSTD_DISABLE_ASM
IconChangerTS_OBJCFLAGS = -fobjc-arc -Wall
IconChangerTS_CODESIGN_FLAGS = -Sentitlements.plist
IconChangerTS_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk

tipa: stage
	@rm -rf build
	@mkdir -p build/Payload
	@cp -R "$(THEOS_STAGING_DIR)/Applications/$(APPLICATION_NAME).app" build/Payload/
	@cd build && zip -qr "IconChanger-TS.ipa" Payload
	@cp "build/IconChanger-TS.ipa" "build/IconChanger-TS.tipa"
	@echo "Built build/IconChanger-TS.ipa and build/IconChanger-TS.tipa"
