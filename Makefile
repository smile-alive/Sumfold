ENGINE := Packages/SumfoldEngine
# Spotlight 会跳过 *.noindex 目录，构建出的 app 不会和已安装的 app 一起出现在搜索里。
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

# testable import 会让 engine 带 -enable-testing 编译，关掉耗时预算所依赖的优化。
bench:
	swift test --package-path $(ENGINE) -c release --disable-testable-imports --filter SumfoldEngineBenchmarks

# git ls-files 排除构建产物并遵循 .gitignore。它先单独运行，这样失败（例如目录不是 git 仓库）
# 会让 target 终止，而不是什么都没 lint 就通过。
SWIFT_FILES = git ls-files -z -co --exclude-standard '*.swift' > build/swift-files || exit 1

lint:
	@mkdir -p build && $(SWIFT_FILES) && xargs -0 swift format lint --strict --parallel < build/swift-files

format:
	@mkdir -p build && $(SWIFT_FILES) && xargs -0 swift format format --in-place --parallel < build/swift-files

check: lint test bench build

# 运行中的 app 重新构建后仍是旧代码，`open` 只会把它切到前台，所以先退出。
run: build
	@pkill -x Sumfold && while pgrep -qx Sumfold; do sleep 0.2; done; true
	open $(APP)

hooks:
	git config core.hooksPath .githooks

clean:
	trash build Sumfold.xcodeproj $(ENGINE)/.build 2>/dev/null || true
