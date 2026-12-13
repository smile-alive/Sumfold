ENGINE := Packages/SumfoldEngine
# 让 Spotlight 跳过构建目录，避免搜索结果出现两个 Sumfold。
DERIVED := build/DerivedData.noindex
APP := $(DERIVED)/Build/Products/Debug/Sumfold.app
XCODEBUILD := xcodebuild -project Sumfold.xcodeproj -scheme Sumfold -destination 'platform=macOS,arch=arm64' \
	-derivedDataPath $(DERIVED) -quiet

.PHONY: help generate build test bench lint format check run hooks clean

help:
	@echo "generate  create Sumfold.xcodeproj from project.yml"
	@echo "build     build the app (Debug)"
	@echo "test      run the SumfoldEngine unit tests"
	@echo "bench     run the SumfoldEngine timing budgets in a release build"
	@echo "lint      check formatting and lint rules, fails on any finding"
	@echo "format    rewrite sources in place"
	@echo "check     lint + test + bench + build, the gate before committing"
	@echo "run       build, quit the running app, launch the new one"
	@echo "hooks     run make lint before every git commit"

generate:
	xcodegen generate --quiet

build: generate
	$(XCODEBUILD) -configuration Debug build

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

check: lint test bench build

# 先退出旧进程，否则 open 只会激活旧版本。
run: build
	@pkill -x Sumfold && while pgrep -qx Sumfold; do sleep 0.2; done; true
	open $(APP)

hooks:
	git config core.hooksPath .githooks

clean:
	trash build Sumfold.xcodeproj $(ENGINE)/.build 2>/dev/null || true
