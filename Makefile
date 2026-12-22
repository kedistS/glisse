# Glisse — build & packaging
#
# The SwiftPM package produces a plain Mach-O executable. macOS needs a real
# .app bundle for: LSUIElement (no Dock icon), a stable bundle identifier for
# SMAppService login-item registration, and code
# signing. This Makefile assembles that bundle.
#
# Common targets:
#   make            debug build + bundle  -> build/Glissé Local.app
#   make release    optimised build       -> dist/Glissé Local.app
#   make run        install or update locally, then launch
#   make diagnose   run the trackpad diagnostic in the terminal
#   make check      offline network and gesture checks
#   make test       unit + fuzz tests
#   make dmg        dist/Glissé Local.dmg (after `make release`)
#   make icon       regenerate Resources/AppIcon.icns
#   make clean

SHELL := /bin/bash

# Keep SwiftPM's database off synced or backed-up project folders. Each
# checkout gets its own disposable cache in the current user's temp directory.
LOCAL_CACHE = $(shell /usr/bin/getconf DARWIN_USER_TEMP_DIR)glisse-$(shell pwd -P | /usr/bin/cksum | /usr/bin/cut -d' ' -f1)

# Executable / SwiftPM product name: ASCII, because it is also the process name.
APP_NAME      := GlisseLocal
# What the bundle is called on disk and in the UI.
APP_BUNDLE    := Glissé Local
BUNDLE_ID     := local.glisse.Trackpad
CONFIG        ?= debug
BUILD_DIR     := build
DIST_DIR      := dist
RES_DIR       := Resources

# Reuse only Glissé's own identity for release builds. Never create keys
# during a build. Explicit CODESIGN_IDENTITY (including -) takes precedence.
CODESIGN_IDENTITY ?= auto
define resolve_identity
identity="$(CODESIGN_IDENTITY)"; \
if [ "$$identity" = auto ]; then \
    identity=-; \
    if [ "$(CONFIG)" = release ] && [ -f "$$HOME/Library/Keychains/login.keychain-db" ]; then \
        identities="$$(/usr/bin/security find-identity -p codesigning "$$HOME/Library/Keychains/login.keychain-db")"; \
        identity="$$(printf '%s\n' "$$identities" | /usr/bin/awk '/"Glisse Local Signing"/ && length($$2)==40 { if (key && key != $$2) exit 1; key=$$2 } END { print key ? key : "-" }')" \
            || { echo "Multiple Glisse signing keys. Specify CODESIGN_IDENTITY." >&2; exit 1; }; \
    fi; \
fi
endef

SWIFT         := swift
SWIFT_FLAGS   :=

# Use a real Xcode if one is present but not selected; SwiftPM works with the
# Command Line Tools alone, so this is only a convenience.
ifeq ($(origin DEVELOPER_DIR), undefined)
  ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
    export DEVELOPER_DIR := /Applications/Xcode.app/Contents/Developer
  else ifneq ($(wildcard /Applications/Xcode-beta.app/Contents/Developer),)
    export DEVELOPER_DIR := /Applications/Xcode-beta.app/Contents/Developer
  endif
endif

.PHONY: all debug release build bundle run diagnose diagnose-appkit probe selftest haptictest test clean dmg icon signing-identity print-bin

all: debug

debug: CONFIG := debug
debug: bundle

release: CONFIG := release
release: bundle

build:
	$(SWIFT) build -c $(CONFIG) --product $(APP_NAME) $(SWIFT_FLAGS)

print-bin:
	@$(SWIFT) build -c $(CONFIG) --show-bin-path

# ---------------------------------------------------------------------------
# Bundle assembly
# ---------------------------------------------------------------------------
bundle: build
	@set -euo pipefail; \
	$(resolve_identity); \
	BIN_PATH="$$($(SWIFT) build -c $(CONFIG) --show-bin-path)"; \
	if [ "$(CONFIG)" = "release" ]; then OUT_DIR="$(DIST_DIR)"; else OUT_DIR="$(BUILD_DIR)"; fi; \
	APP="$$OUT_DIR/$(APP_BUNDLE).app"; \
	rm -rf "$$APP"; \
	mkdir -p "$$APP/Contents/MacOS" "$$APP/Contents/Resources"; \
	cp "$$BIN_PATH/$(APP_NAME)" "$$APP/Contents/MacOS/$(APP_NAME)"; \
	cp "$(RES_DIR)/Info.plist" "$$APP/Contents/Info.plist"; \
	cp LICENSE "$$APP/Contents/Resources/"; \
	if [ -f "$(RES_DIR)/AppIcon.icns" ]; then cp "$(RES_DIR)/AppIcon.icns" "$$APP/Contents/Resources/AppIcon.icns"; fi; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(BUNDLE_ID)" "$$APP/Contents/Info.plist" >/dev/null; \
	echo "--> codesign ($$identity)"; \
	codesign --force --options runtime --timestamp=none --sign "$$identity" "$$APP"; \
	codesign --verify --strict --verbose "$$APP"; \
	echo ""; \
	echo "Built $$APP"; \
	du -sh "$$APP" | sed 's/^/    size: /'

run: CONFIG := release
run:
	$(SWIFT) build --scratch-path "$(LOCAL_CACHE)" -c $(CONFIG) --product $(APP_NAME) $(SWIFT_FLAGS)
	@set -euo pipefail; \
	$(resolve_identity); \
	BIN_PATH="$$($(SWIFT) build --scratch-path "$(LOCAL_CACHE)" -c $(CONFIG) --show-bin-path)"; \
	$(SWIFT) Scripts/run.swift "$$BIN_PATH/$(APP_NAME)" "$$identity"

# Terminal diagnostic: prints live normalised trackpad touch frames.
diagnose: build
	@set -euo pipefail; \
	BIN_PATH="$$($(SWIFT) build -c $(CONFIG) --show-bin-path)"; \
	"$$BIN_PATH/$(APP_NAME)" --diagnose

# Same, but forced onto the public NSTouch fallback source.
diagnose-appkit: build
	@set -euo pipefail; \
	BIN_PATH="$$($(SWIFT) build -c $(CONFIG) --show-bin-path)"; \
	"$$BIN_PATH/$(APP_NAME)" --diagnose --source appkit

probe: build
	@set -euo pipefail; \
	BIN_PATH="$$($(SWIFT) build -c $(CONFIG) --show-bin-path)"; \
	"$$BIN_PATH/$(APP_NAME)" --probe

# Exercises the real volume/brightness paths and restores what it changed.
selftest: build
	@set -euo pipefail; \
	BIN_PATH="$$($(SWIFT) build -c $(CONFIG) --show-bin-path)"; \
	"$$BIN_PATH/$(APP_NAME)" --selftest

# Fires every trackpad actuation pattern in turn so the strength mapping can be
# calibrated by feel. Rest a finger on the trackpad while it runs.
haptictest: build
	@set -euo pipefail; \
	BIN_PATH="$$($(SWIFT) build -c $(CONFIG) --show-bin-path)"; \
	"$$BIN_PATH/$(APP_NAME)" --haptictest

.PHONY: verify check check-features check-network
verify:
	codesign --verify --deep --strict --verbose "$(DIST_DIR)/$(APP_BUNDLE).app"
	"$(DIST_DIR)/$(APP_BUNDLE).app/Contents/MacOS/$(APP_NAME)" --version

check: check-network check-features

check-features:
	$(SWIFT) run --scratch-path "$(LOCAL_CACHE)" -c release LocalChecks

check-network:
	@mkdir -p .build/checks
	/usr/bin/clang -Wall -Wextra -Werror -ISources/GlissePrivate/include \
	    Checks/NetworkPolicyTest.c Sources/GlissePrivate/GLNetworkPolicy.c -o .build/checks/network-policy
	.build/checks/network-policy

test:
	$(SWIFT) test

# ---------------------------------------------------------------------------
# Icon: generated from code (no third-party artwork).
# ---------------------------------------------------------------------------
icon:
	@$(SHELL) Scripts/make-icon.sh

# ---------------------------------------------------------------------------
# Disk image
# ---------------------------------------------------------------------------
dmg:
	@set -euo pipefail; \
	test -d "$(DIST_DIR)/$(APP_BUNDLE).app" || { echo "run 'make release' first"; exit 1; }; \
	rm -f "$(DIST_DIR)/$(APP_BUNDLE).dmg"; \
	STAGE="$$(mktemp -d)"; \
	cp -R "$(DIST_DIR)/$(APP_BUNDLE).app" "$$STAGE/"; \
	ln -s /Applications "$$STAGE/Applications"; \
	hdiutil create -volname "$(APP_BUNDLE)" -srcfolder "$$STAGE" -ov -format UDZO \
	    "$(DIST_DIR)/$(APP_BUNDLE).dmg" >/dev/null; \
	rm -rf "$$STAGE"; \
	echo "Built $(DIST_DIR)/$(APP_BUNDLE).dmg"

clean:
	rm -rf .build $(BUILD_DIR) $(DIST_DIR)

# Creates a stable self-signed identity for repeatable signing across rebuilds.
# Touches only the login keychain; see the script header.
signing-identity:
	@$(SHELL) Scripts/make-signing-identity.sh
