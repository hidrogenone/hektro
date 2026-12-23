SHELL := /bin/bash
.SHELLFLAGS := -eo pipefail -c
.PHONY: gen kit-test app-model-test app-test-guard app-test app-build test

# /usr/bin/make is GNU Make 3.81, which ignores .SHELLFLAGS: every recipe line that pipes
# into tee sets pipefail itself, or a failed xcodebuild would exit 0.
# SwiftTerm ships a build-tool plugin; a non-interactive xcodebuild cannot show Xcode's
# "Trust & Enable" prompt, so plugin validation is skipped explicitly.
XCB := xcodebuild -skipPackagePluginValidation -skipMacroValidation -project HidroVibe.xcodeproj -scheme HidroVibe -destination 'platform=macOS'

# xcodebuild keeps the app's resolved pins in the generated project's own workspace file. With none there it
# writes them into Packages/HidroVibeKit/Package.resolved (the local package), which `swift test` then rewrites
# without Sparkle: a diff ping-pong. Seeding the workspace file from the committed App.Package.resolved stops it.
SWIFTPM_WS := HidroVibe.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
gen:
	xcodegen generate
	mkdir -p $(SWIFTPM_WS)
	cp App.Package.resolved $(SWIFTPM_WS)/Package.resolved

kit-test:
	cd Packages/HidroVibeKit && swift test

# Unhosted model checks never launch the app or drive the pointer. Keep preferences isolated too.
app-model-test:
	HV_DATA_DIR=/tmp/hektro-app-model-tests swift test

# XCUITest terminates every running app with the bundle id it launches, and you may be running
# com.hidrogenone.Hektro. So the UI tests build com.hidrogenone.Hektro.dev
# (HEKTRO_BUNDLE_SUFFIX=.dev), and this guard refuses to go on unless the built test app's
# CFBundleIdentifier really ends in ".dev".
app-test-guard: gen
	mkdir -p build
	set -o pipefail; $(XCB) HEKTRO_BUNDLE_SUFFIX=.dev build-for-testing 2>&1 | tee build/app-test-guard.log
	@dir=$$($(XCB) HEKTRO_BUNDLE_SUFFIX=.dev -showBuildSettings 2>/dev/null | sed -n 's/^ *BUILT_PRODUCTS_DIR = //p' | head -1); \
	id=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$$dir/Hektro.app/Contents/Info.plist" 2>/dev/null); \
	case "$$id" in \
	  *.dev) echo "UI-test app: $$id";; \
	  *) echo "REFUSED: the UI-test app's bundle id is '$$id', not *.dev; XCUITest would quit your installed Hektro" >&2; exit 1;; \
	esac

# Builds the app and runs the HidroVibeUITests UI tests (they drive the real pointer for ~15 s).
# The sandboxed UI-test runner cannot delete the HV_DATA_DIR it gives the app (/tmp/hvui-*),
# so the recipe removes them afterwards and then exits with xcodebuild's own status.
app-test: gen app-test-guard
	mkdir -p build
	set -o pipefail; $(XCB) HEKTRO_BUNDLE_SUFFIX=.dev test 2>&1 | tee build/app-test.log; status=$$?; rm -rf /tmp/hvui-*; exit $$status

# Debug app at a fixed path for manual runs: build/dd/Build/Products/Debug/Hektro.app
app-build: gen
	mkdir -p build
	set -o pipefail; $(XCB) -derivedDataPath build/dd build 2>&1 | tee build/app-build.log

test: kit-test app-test
