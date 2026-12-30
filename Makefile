# 让 Spotlight 跳过构建目录，避免搜到两份同名的 app。
DERIVED := build/DerivedData.noindex
CORE := Packages/SumfoldEngine
# 本机的签名信息只从环境变量读，不写进仓库。
APP_BUNDLE_PREFIX ?= app
BUNDLE_ID := $(APP_BUNDLE_PREFIX).sumfold.Sumfold
# Team ID 和设备标识由 shell 展开，make 回显命令时只显示变量名。
XCODEBUILD := xcodebuild -project Sumfold.xcodeproj -derivedDataPath $(DERIVED) -quiet \
	APP_TEAM_ID="$$APP_TEAM_ID" APP_BUNDLE_PREFIX=$(APP_BUNDLE_PREFIX)
# 没有 Team ID 时用临时签名，只用来确认能编译。
XCODEBUILD_MAC := $(XCODEBUILD) -scheme Sumfold -destination 'platform=macOS,arch=arm64' \
	$(if $(APP_TEAM_ID),,CODE_SIGN_IDENTITY=-)
APP := $(DERIVED)/Build/Products/Debug/Sumfold.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/Sumfold.app
DMGBUILD_VERSION := 2.0.0
DMGBUILD_ENV := build/dmgbuild-$(DMGBUILD_VERSION)
DMGBUILD := $(DMGBUILD_ENV)/bin/dmgbuild
# 请 app 自己退出，让它走完保存。15 秒内没退出就停下，不强杀，强杀会丢掉还没保存的内容。
# 用 lsappinfo 判断是否退出：pgrep 会把模拟器里同名的 app 算进去，
# 而且要等 LaunchServices 注销旧实例，否则 open 仍会尝试激活它并报 -600。
QUIT = osascript -l JavaScript -e 'ObjC.import("AppKit"); var apps = $$.NSRunningApplication.runningApplicationsWithBundleIdentifier("$(BUNDLE_ID)"); for (var i = 0; i < apps.count; i++) apps.objectAtIndex(i).terminate' >/dev/null; \
	for i in $$(seq 1 75); do [ -z "$$(lsappinfo find bundleid=$(BUNDLE_ID))" ] && break; sleep 0.2; done; \
	if [ -n "$$(lsappinfo find bundleid=$(BUNDLE_ID))" ]; then echo "error: Sumfold is still running, quit it and run again"; exit 1; fi
IOS_SIM ?= iPhone 18 Pro
IPAD_SIM ?= iPad Pro 13-inch (M5)
XCODEBUILD_IOS := $(XCODEBUILD) -scheme Sumfold-iOS
IOS_APP := $(DERIVED)/Build/Products/Debug-iphonesimulator/Sumfold.app
DEVICE_APP := $(DERIVED)/Build/Products/Release-iphoneos/Sumfold.app

.PHONY: help generate test bench lint format check hooks clean

help:
	@awk -F ':.*## ' '/^[a-z-]+:.*## / { printf "%-15s %s\n", $$1, $$2 }' Makefile

need-%:
	@test -n "$${$*}" || { echo "error: $* is not set, see Install in README.md"; exit 1; }

generate: ## create Sumfold.xcodeproj from project.yml
	xcodegen generate --quiet

test: ## run the engine and library unit tests
	swift test --package-path $(CORE) --skip SumfoldEngineBenchmarks

# -enable-testing 会关闭性能测试依赖的优化。
bench: ## run the timing budgets in a release build
	swift test --package-path $(CORE) -c release --disable-testable-imports --filter SumfoldEngineBenchmarks

# 单独检查 git ls-files 的退出状态，避免获取文件列表失败时 lint 误报通过。
SWIFT_FILES = git ls-files -z -co --exclude-standard '*.swift' > build/swift-files || exit 1

lint: ## check formatting and lint rules, fails on any finding
	@mkdir -p build && $(SWIFT_FILES) && xargs -0 swift format lint --strict --parallel < build/swift-files

format: ## rewrite sources in place
	@mkdir -p build && $(SWIFT_FILES) && xargs -0 swift format format --in-place --parallel < build/swift-files

check: lint test bench build build-ios ## lint, tests, timing budgets and both app builds, the gate before committing

hooks: ## run make lint before every git commit
	git config core.hooksPath .githooks

clean: ## move build outputs and the generated project to the Trash
	trash build Sumfold.xcodeproj $(CORE)/.build 2>/dev/null || true

.PHONY: build run release install dmg

build: generate ## build the Mac app (Debug)
	$(XCODEBUILD_MAC) -configuration Debug build

run: need-APP_TEAM_ID build ## build, quit the running Mac app, launch the new one
	@$(QUIT)
	open $(APP)

release: need-APP_TEAM_ID generate
	$(XCODEBUILD_MAC) -configuration Release build

install: release ## replace /Applications/Sumfold.app with a fresh Release build and launch it
	@$(QUIT)
	@if [ -e /Applications/Sumfold.app ]; then trash /Applications/Sumfold.app; fi
	ditto $(RELEASE_APP) /Applications/Sumfold.app
	open /Applications/Sumfold.app

# 用 dmgbuild，因为它直接写 .DS_Store，不像 create-dmg 那样要打开 Finder 窗口。
$(DMGBUILD):
	python3 -m venv $(DMGBUILD_ENV)
	$(DMGBUILD_ENV)/bin/pip install --quiet --disable-pip-version-check dmgbuild==$(DMGBUILD_VERSION)

dmg: release $(DMGBUILD) ## pack the Release Mac app into build/Sumfold-<version>.dmg
	@version=$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' $(RELEASE_APP)/Contents/Info.plist) && \
		$(DMGBUILD) -s DMG/settings.py -D app=$(RELEASE_APP) Sumfold build/Sumfold-$$version.dmg && \
		echo "built build/Sumfold-$$version.dmg"

.PHONY: build-ios test-ui screenshots run-ios release-ios device

build-ios: generate ## build the iOS app for the simulator (Debug)
	$(XCODEBUILD_IOS) -destination 'generic/platform=iOS Simulator' -configuration Debug build

# 截图保存在 build/ui-tests.xcresult，可用 Xcode 打开查看。
test-ui: generate ## run the library model tests and the iOS UI smoke tests on a simulator
	@trash build/ui-tests.xcresult 2>/dev/null; true
	$(XCODEBUILD_IOS) -destination 'platform=iOS Simulator,name=$(IOS_SIM)' \
		-resultBundlePath build/ui-tests.xcresult test

# Mac 的图不在内：Mac 的界面测试会占用鼠标和前台。
screenshots: generate ## retake the iPhone and iPad images in docs/images (IOS_SIM and IPAD_SIM)
	iOSScreenshots/capture.sh "$(IOS_SIM)" "$(IPAD_SIM)"

run-ios: build-ios ## build, install and launch on a simulator (IOS_SIM="iPhone 18 Pro")
	xcrun simctl bootstatus "$(IOS_SIM)" -b
	xcrun simctl install "$(IOS_SIM)" $(IOS_APP)
	xcrun simctl launch --terminate-running-process "$(IOS_SIM)" $(BUNDLE_ID)

release-ios: need-APP_TEAM_ID need-APP_DEVICE_ID generate
	$(XCODEBUILD_IOS) -destination "id=$$APP_DEVICE_ID" -configuration Release -allowProvisioningUpdates build

# 免费账号签的 app 7 天后失效，重新运行一次即可，数据还在。
device: release-ios ## build (Release), install and launch on the iPhone in APP_DEVICE_ID
	xcrun devicectl device install app --device "$$APP_DEVICE_ID" $(DEVICE_APP)
	xcrun devicectl device process launch --device "$$APP_DEVICE_ID" --terminate-existing $(BUNDLE_ID)
