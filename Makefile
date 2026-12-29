DEBUG ?= 0
export DEBUG
ifeq ($(DEBUG),1)
OPT_CFLAGS := -O0
OPT_SWIFTFLAGS := -Onone
else
OPT_CFLAGS := -O2
OPT_SWIFTFLAGS := -O
endif
SDK := $(shell xcrun --show-sdk-path)
CFLAGS := -fobjc-arc -Wall -Wextra -g $(OPT_CFLAGS) -F$(SDK)/System/Library/PrivateFrameworks
LDLIBS := -framework Foundation -framework CoreBrightness -framework Security
PREFIX ?= /usr/local
SIGN_IDENTITY ?= -
ifeq ($(strip $(SIGN_IDENTITY)),-)
TIMESTAMP_FLAG :=
else
TIMESTAMP_FLAG := --timestamp
endif
VERSION := $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' swift/Info.plist)
WARMTH_OBJC := Warmth.m WarmthLicense.m WarmthNetwork.m
SHARED := $(WARMTH_OBJC) Warmth.h WarmthInternal.h CBBlueLightClient.h
LOGIC := WarmthLogic.m WarmthLogic.h
# The license server, compiled into nightshift: an https origin, for example
#   make package LICENSE_SERVER=https://license.example.com
# Without it, those builds have no license server (buy and renew report it
# unreachable); make package refuses to run. The value goes to the compiler
# from the environment, never pasted into a shell command, and the test
# builds never see it.
LICENSE_SERVER ?=
export LICENSE_SERVER
SERVER_FLAGS = $(if $(LICENSE_SERVER),-DWARMTH_LICENSE_SERVER="\"$$LICENSE_SERVER\"")
# The Swift rewrite: its own app, bundle id and build folder.
SWIFT_APP := Warmth.app
SWIFT_BUILD := build/swift
# The value the release binaries were built with. When it changes they are
# removed here, as the Makefile is read, so they are rebuilt: make 3.81
# compares whole seconds, so a newer stamp alone could be missed.
LICENSE_STAMP := .license-server
DEBUG_STAMP := .build-debug
MAKE_DRY_RUN := $(findstring n,$(firstword -$(MAKEFLAGS)))
NON_BUILD_GOALS := clean hooks secret-scan workspace-open-check
ONLY_NON_BUILD := $(and $(MAKECMDGOALS),$(filter-out $(NON_BUILD_GOALS),$(MAKECMDGOALS)))
SKIP_STAMPS := $(or $(MAKE_DRY_RUN),$(and $(MAKECMDGOALS),$(if $(ONLY_NON_BUILD),,1)))
LICENSE_QUOTED := '$(subst ','\'',$(LICENSE_SERVER))'
DEBUG_QUOTED := '$(subst ','\'',$(DEBUG))'
ifeq ($(SKIP_STAMPS),)
$(shell printf '%s\n' $(LICENSE_QUOTED) | cmp -s - $(LICENSE_STAMP) || { rm -f warmth warmth-swift build/swift/Warmth-app.o $(SWIFT_APP)/Contents/MacOS/warmth-swift; printf '%s\n' $(LICENSE_QUOTED) > $(LICENSE_STAMP); })
$(shell printf '%s\n' $(DEBUG_QUOTED) | cmp -s - $(DEBUG_STAMP) || { rm -f warmth warmth-swift build/swift/*.o $(SWIFT_APP)/Contents/MacOS/warmth-swift warmth-tests logic-tests swift-tests warmth-testkey warmth-cli-test license-server-check; printf '%s\n' $(DEBUG_QUOTED) > $(DEBUG_STAMP); })
endif
$(LICENSE_STAMP):
	printf '%s\n' $(LICENSE_QUOTED) > $@
DIST := dist
STAGE := $(DIST)/root
DMG_STAGE := $(DIST)/dmg
ZIP := $(DIST)/Warmth.zip
DMG := $(DIST)/Warmth.dmg
CHECKSUMS := $(DIST)/SHA256SUMS.txt
NOTARY_PROFILE ?=
SWIFT_SRC := swift/main.swift swift/App.swift swift/WarmthClient.swift swift/Warmth.swift swift/WarmthHold.swift swift/HotKeys.swift swift/SunSchedule.swift swift/Ramp.swift swift/MenuModel.swift swift/MenuControls.swift swift/MenuSections.swift swift/MenuPanel.swift swift/CLIInstaller.swift swift/Updater.swift swift/Telemetry.swift swift/Settings.swift swift/SettingsViews.swift swift/SettingsShortcuts.swift swift/SettingsCLI.swift swift/SettingsTelemetry.swift swift/SettingsAbout.swift swift/SettingsUpdates.swift swift/WelcomeSheet.swift swift/CommandWire.swift swift/CommandListener.swift
# Targets macOS 14.0+ (Sonoma and later) on Apple Silicon (arm64).
# Intel x86_64 is intentionally unsupported because CoreBrightness private
# ObjC type encodings differ on x86_64 (BOOL is `c` vs `B`) and require
# verification on Intel hardware (see Warmth.m).
MACOS_MIN ?= 14.0
SWIFT_TARGET := -target arm64-apple-macos$(MACOS_MIN)
SWIFTFLAGS := -swift-version 6 -warnings-as-errors -g $(OPT_SWIFTFLAGS) $(SWIFT_TARGET)
SWIFT_FRAMEWORKS := -framework AppKit -framework Carbon -framework SkyLight -framework ServiceManagement -framework UserNotifications

all: warmth $(SWIFT_APP)/Contents/MacOS/warmth-swift

debug:
	$(MAKE) DEBUG=1 all

test: secret-scan workspace-open-check warmth warmth-cli-test warmth-tests logic-tests server-test license-server-check warmth-swift swift-tests
	./warmth-tests
	./logic-tests
	./swift-tests
	WARMTH_CLI_BIN=./warmth-cli-test sh tests/cli.sh
	sh tests/license-server.sh
	python3 scripts/check-live-drag.py

# Stripe-shaped values in the tracked tree, and the webhook source of truth.
# Prints file, line, and key name, never the value. server/.env is ignored.
secret-scan:
	sh scripts/scan-secrets.sh tree
	sh scripts/scan-secrets.sh self-test
	sh scripts/check-server-webhook.sh

# Settings opens URLs only through rampWorkspaceURL (both verdicts).
workspace-open-check:
	sh scripts/check-workspace-open.sh

# The license server's tests: test.js needs only Node; prove.js also runs
# the license command of warmth-testkey. Both sign with a throwaway key.
server-test: warmth-testkey
	@test -d server/node_modules || { echo "server/node_modules is missing: run (cd server && npm ci)" >&2; exit 1; }
	cd server && node test.js
	cd server && node prove.js

warmth: main.m $(SHARED) $(LOGIC) $(LICENSE_STAMP)
	clang $(CFLAGS) $(SWIFT_TARGET) $(SERVER_FLAGS) $(LDLIBS) -o $@ main.m $(WARMTH_OBJC) WarmthLogic.m

warmth-tests: tests/check.m $(SHARED) $(LOGIC)
	clang $(CFLAGS) -DWARMTH_UNIT_TESTS -I. $(LDLIBS) -o $@ tests/check.m $(WARMTH_OBJC) WarmthLogic.m

logic-tests: tests/logic.m $(LOGIC)
	clang $(CFLAGS) -I. -o $@ tests/logic.m WarmthLogic.m

# The CLI with WARMTH_TEST_KEYS: takes its license public key from the
# environment. For server/prove.js only; never installed or packaged.
warmth-testkey: main.m $(SHARED) $(LOGIC)
	clang $(CFLAGS) $(SWIFT_TARGET) -DWARMTH_TEST_KEYS $(LDLIBS) -o $@ main.m $(WARMTH_OBJC) WarmthLogic.m

# The CLI without LICENSE_SERVER, so tests/cli.sh never hits a live server.
warmth-cli-test: main.m $(SHARED) $(LOGIC)
	clang $(CFLAGS) $(SWIFT_TARGET) $(LDLIBS) -o $@ main.m $(WARMTH_OBJC) WarmthLogic.m

# Checks LICENSE_SERVER with the app's own rule, for make package.
license-server-check: scripts/license-server-check.m $(LOGIC)
	clang $(CFLAGS) -I. -o $@ scripts/license-server-check.m WarmthLogic.m

swift: $(SWIFT_APP)/Contents/MacOS/warmth-swift

$(SWIFT_BUILD)/%.o: %.m $(SHARED) $(LOGIC)
	mkdir -p $(SWIFT_BUILD)
	clang $(CFLAGS) $(SWIFT_TARGET) -c -o $@ $<

$(SWIFT_BUILD)/Warmth-app.o: Warmth.m $(SHARED) $(LOGIC) $(LICENSE_STAMP)
	mkdir -p $(SWIFT_BUILD)
	clang $(CFLAGS) $(SERVER_FLAGS) $(SWIFT_TARGET) -c -o $@ Warmth.m

$(SWIFT_BUILD)/menu_bridge.o: swift/menu_bridge.m swift/CWarmth/MenuBridge.h $(SHARED)
	mkdir -p $(SWIFT_BUILD)
	clang $(CFLAGS) $(SWIFT_TARGET) -c -o $@ swift/menu_bridge.m

warmth-swift: $(SWIFT_SRC) swift/CWarmth/module.modulemap swift/CWarmth/MenuBridge.h $(SWIFT_BUILD)/Warmth-app.o $(SWIFT_BUILD)/WarmthLicense.o $(SWIFT_BUILD)/WarmthNetwork.o $(SWIFT_BUILD)/WarmthLogic.o $(SWIFT_BUILD)/menu_bridge.o
	swiftc $(SWIFTFLAGS) -F$(SDK)/System/Library/PrivateFrameworks -I swift/CWarmth $(LDLIBS) $(SWIFT_FRAMEWORKS) -Xlinker -dead_strip -o $@ $(SWIFT_SRC) $(SWIFT_BUILD)/Warmth-app.o $(SWIFT_BUILD)/WarmthLicense.o $(SWIFT_BUILD)/WarmthNetwork.o $(SWIFT_BUILD)/WarmthLogic.o $(SWIFT_BUILD)/menu_bridge.o

# Links the C ramp math the app uses, so the tests check the same glide.
swift-tests: swift/Tests/main.swift swift/Warmth.swift swift/WarmthHold.swift swift/SunSchedule.swift swift/Ramp.swift swift/MenuModel.swift swift/CLIInstaller.swift swift/Updater.swift swift/Telemetry.swift swift/CommandWire.swift swift/CWarmth/module.modulemap swift/CWarmth/MenuBridge.h Warmth.h WarmthLogic.h $(SWIFT_BUILD)/Warmth.o $(SWIFT_BUILD)/WarmthLicense.o $(SWIFT_BUILD)/WarmthNetwork.o $(SWIFT_BUILD)/WarmthLogic.o
	swiftc $(SWIFTFLAGS) -F$(SDK)/System/Library/PrivateFrameworks -I swift/CWarmth $(LDLIBS) -o $@ swift/Tests/main.swift swift/Warmth.swift swift/WarmthHold.swift swift/SunSchedule.swift swift/Ramp.swift swift/MenuModel.swift swift/CLIInstaller.swift swift/Updater.swift swift/Telemetry.swift swift/CommandWire.swift $(SWIFT_BUILD)/Warmth.o $(SWIFT_BUILD)/WarmthLicense.o $(SWIFT_BUILD)/WarmthNetwork.o $(SWIFT_BUILD)/WarmthLogic.o

$(SWIFT_APP)/Contents/MacOS/warmth-swift: warmth-swift warmth swift/Info.plist swift/Warmth.icns scripts/dev-sign.sh
	mkdir -p $(dir $@) $(SWIFT_APP)/Contents/Resources $(SWIFT_APP)/Contents/Helpers
	rm -rf Nightshift.app NightshiftSwift.app
	cp swift/Info.plist $(SWIFT_APP)/Contents/
	cp swift/Warmth.icns $(SWIFT_APP)/Contents/Resources/Warmth.icns
	cp warmth-swift $@
	install -m 755 warmth $(SWIFT_APP)/Contents/Helpers/warmth
	sh scripts/dev-sign.sh $(SWIFT_APP)

install: all license-server-check
	@./license-server-check install
	install -d "$(PREFIX)/bin"
	install -m 755 warmth "$(PREFIX)/bin"
	rm -rf "$(PREFIX)/Nightshift.app" "$(PREFIX)/Warmth.app"
	cp -R $(SWIFT_APP) "$(PREFIX)/Warmth.app"

uninstall:
	rm -rf "$(PREFIX)/bin/warmth" "$(PREFIX)/Warmth.app"

# A release must carry a usable license server: checked before anything is
# built, so a bad or missing LICENSE_SERVER stops here with the reason.
# Pass SIGN_IDENTITY="Developer ID Application: ..." and NOTARY_PROFILE=<profile>
# to sign with a Developer ID and notarize/staple the DMG.
package: license-server-check
	./license-server-check package
	@if [ -n "$(strip $(NOTARY_PROFILE))" ] && [ -z "$(TIMESTAMP_FLAG)" ]; then \
		echo "NOTARY_PROFILE requires a Developer ID SIGN_IDENTITY" >&2; exit 1; \
	fi
	$(MAKE) DEBUG=0 all
	rm -rf $(STAGE) $(DMG_STAGE) $(ZIP) $(DMG) $(CHECKSUMS)
	mkdir -p $(STAGE)/bin $(DMG_STAGE)
	install -m 755 warmth $(STAGE)/bin/warmth
	cp -R $(SWIFT_APP) $(STAGE)/
	codesign --force --options runtime $(TIMESTAMP_FLAG) --sign "$(SIGN_IDENTITY)" $(STAGE)/$(SWIFT_APP)/Contents/Helpers/warmth
	codesign --force --options runtime $(TIMESTAMP_FLAG) --sign "$(SIGN_IDENTITY)" $(STAGE)/$(SWIFT_APP)/Contents/MacOS/warmth-swift
	codesign --force --options runtime $(TIMESTAMP_FLAG) --sign "$(SIGN_IDENTITY)" $(STAGE)/$(SWIFT_APP)
	codesign --force --options runtime $(TIMESTAMP_FLAG) --sign "$(SIGN_IDENTITY)" $(STAGE)/bin/warmth
	codesign --verify --strict --verbose=2 $(STAGE)/$(SWIFT_APP)/Contents/Helpers/warmth
	codesign --verify --strict --verbose=2 $(STAGE)/$(SWIFT_APP)
	codesign --verify --strict --verbose=2 $(STAGE)/bin/warmth
	ditto -c -k --norsrc $(STAGE) $(ZIP)
	cp -R $(STAGE)/$(SWIFT_APP) $(DMG_STAGE)/
	ln -s /Applications $(DMG_STAGE)/Applications
	hdiutil create -volname "Warmth" -srcfolder $(DMG_STAGE) -ov -format UDZO $(DMG)
	$(if $(TIMESTAMP_FLAG),codesign --force $(TIMESTAMP_FLAG) --sign "$(SIGN_IDENTITY)" $(DMG))
	$(if $(strip $(NOTARY_PROFILE)),xcrun notarytool submit $(DMG) --keychain-profile "$(NOTARY_PROFILE)" --wait && xcrun stapler staple $(DMG))
	cd $(DIST) && shasum -a 256 Warmth.dmg Warmth.zip > SHA256SUMS.txt
	rm -rf $(STAGE) $(DMG_STAGE)
	@echo $(DMG) $(ZIP) $(CHECKSUMS) $(VERSION)

clean:
	rm -rf warmth nightshift warmth-tests nightshift-tests logic-tests warmth-testkey warmth-cli-test nightshift-testkey \
	    license-server-check $(LICENSE_STAMP) $(DEBUG_STAMP) $(DIST) \
	    warmth-swift nightshift-swift swift-tests $(SWIFT_APP) Nightshift.app NightshiftSwift.app build *.dSYM

# Turns on scripts/hooks (the pre-commit secret scan) for this clone.
hooks:
	git config core.hooksPath scripts/hooks

.PHONY: all debug swift test server-test install uninstall package clean hooks secret-scan workspace-open-check
