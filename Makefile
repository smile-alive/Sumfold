ENGINE := Packages/SumfoldEngine
# 让 Spotlight 跳过构建目录，避免搜索结果出现两个 Sumfold。
DERIVED := build/DerivedData.noindex
APP := $(DERIVED)/Build/Products/Debug/Sumfold.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/Sumfold.app
XCODEBUILD := xcodebuild -project Sumfold.xcodeproj -scheme Sumfold -destination 'platform=macOS,arch=arm64' \
	-derivedDataPath $(DERIVED) -quiet
IOS_APP := $(DERIVED)/Build/Products/Debug-iphonesimulator/Sumfold.app
IOS_SIM ?= iPhone 18 Pro
IPAD_SIM ?= iPad Pro 13-inch (M5)
XCODEBUILD_IOS := xcodebuild -project Sumfold.xcodeproj -scheme Sumfold-iOS \
	-destination 'generic/platform=iOS Simulator' -derivedDataPath $(DERIVED) -quiet
DEVICE_APP := $(DERIVED)/Build/Products/Release-iphoneos/Sumfold.app
DMGBUILD_VERSION := 2.0.0
DMGBUILD_ENV := build/dmgbuild-$(DMGBUILD_VERSION)
DMGBUILD := $(DMGBUILD_ENV)/bin/dmgbuild

.PHONY: help generate build build-ios test test-ios screenshots bench lint format check run dmg run-ios device hooks clean

help:
	@echo "generate  create Sumfold.xcodeproj from project.yml"
	@echo "build     build the Mac app (Debug)"
	@echo "build-ios build the iOS app for the simulator (Debug)"
	@echo "test      run the SumfoldEngine unit tests"
	@echo "test-ios  run the LibraryModel tests and the iOS UI smoke test on a simulator, screenshots in build/ui-tests.xcresult"
	@echo "screenshots  retake the iPhone and iPad README images in docs/images (IOS_SIM and IPAD_SIM to change simulators)"
	@echo "bench     run the SumfoldEngine timing budgets in a release build"
	@echo "lint      check formatting and lint rules, fails on any finding"
	@echo "format    rewrite sources in place"
	@echo "check     lint + test + bench + build + build-ios, the gate before committing"
	@echo "run       build, quit the running Mac app, launch the new one"
	@echo "dmg       build the Mac app (Release) and pack it into build/Sumfold-<version>.dmg"
	@echo "run-ios   build, install and launch on a simulator (IOS_SIM=\"iPhone 18 Pro\")"
	@echo "device    build (Release), sign, install and launch on an iPhone (DEVICE=<udid>)"
	@echo "hooks     run make lint before every git commit"

generate:
	xcodegen generate --quiet

build: generate
	$(XCODEBUILD) -configuration Debug build

build-ios: generate
	$(XCODEBUILD_IOS) -configuration Debug build

# 截图保存在 build/ui-tests.xcresult，可用 Xcode 打开查看。
test-ios: generate
	@trash build/ui-tests.xcresult 2>/dev/null; true
	xcodebuild -project Sumfold.xcodeproj -scheme Sumfold-iOS -destination 'platform=iOS Simulator,name=$(IOS_SIM)' \
		-derivedDataPath $(DERIVED) -resultBundlePath build/ui-tests.xcresult -quiet test

# Mac 的图不在内：Mac 的界面测试会占用鼠标和前台。
screenshots: generate
	iOSScreenshots/capture.sh "$(IOS_SIM)" "$(IPAD_SIM)"

test:
	swift test --package-path $(ENGINE) --skip SumfoldEngineBenchmarks

# -enable-testing 会关闭性能测试依赖的优化。
bench:
	swift test --package-path $(ENGINE) -c release --disable-testable-imports --filter SumfoldEngineBenchmarks

# 单独检查 git ls-files 的退出状态，避免获取文件列表失败时 lint 误报通过。
SWIFT_FILES = git ls-files -z -co --exclude-standard '*.swift' > build/swift-files || exit 1

lint:
	@mkdir -p build && $(SWIFT_FILES) && xargs -0 swift format lint --strict --parallel < build/swift-files

format:
	@mkdir -p build && $(SWIFT_FILES) && xargs -0 swift format format --in-place --parallel < build/swift-files

check: lint test bench build build-ios

# 先退出旧进程，否则 open 只会激活旧版本。
run: build
	@pkill -x Sumfold && while pgrep -qx Sumfold; do sleep 0.2; done; true
	open $(APP)

# 用 dmgbuild，因为它直接写 .DS_Store，不像 create-dmg 那样要打开 Finder 窗口。
$(DMGBUILD):
	python3 -m venv $(DMGBUILD_ENV)
	$(DMGBUILD_ENV)/bin/pip install --quiet --disable-pip-version-check dmgbuild==$(DMGBUILD_VERSION)

dmg: generate $(DMGBUILD)
	$(XCODEBUILD) -configuration Release build
	@version=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $(RELEASE_APP)/Contents/Info.plist) && \
		$(DMGBUILD) -s DMG/settings.py -D app=$(RELEASE_APP) Sumfold build/Sumfold-$$version.dmg && \
		echo "built build/Sumfold-$$version.dmg"

# 模拟器已启动时 boot 会报错，忽略即可。
run-ios: build-ios
	@xcrun simctl boot "$(IOS_SIM)" 2>/dev/null; true
	open -a Simulator
	xcrun simctl install "$(IOS_SIM)" $(IOS_APP)
	xcrun simctl launch --terminate-running-process "$(IOS_SIM)" app.sumfold.Sumfold

# 真机要描述文件，由 Xcode 按登录的账号自动生成；Team ID 取自 Config/Local.xcconfig。
# UDID 用 xcrun devicectl list devices 查。
device: generate
	@test -n "$(DEVICE)" || { echo "usage: make device DEVICE=<device udid>"; exit 1; }
	xcodebuild build -project Sumfold.xcodeproj -scheme Sumfold-iOS -configuration Release -destination 'id=$(DEVICE)' \
		-derivedDataPath $(DERIVED) -quiet -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic
	xcrun devicectl device install app --device $(DEVICE) $(DEVICE_APP)
	xcrun devicectl device process launch --device $(DEVICE) --terminate-existing app.sumfold.Sumfold

hooks:
	git config core.hooksPath .githooks

clean:
	trash build Sumfold.xcodeproj $(ENGINE)/.build 2>/dev/null || true
