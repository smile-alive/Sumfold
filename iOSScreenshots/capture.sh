#!/bin/bash
# 重拍 docs/images 里的 iPhone 和 iPad 截图。用法：capture.sh <iPhone 模拟器名称> <iPad 模拟器名称>
set -euo pipefail
cd "$(dirname "$0")/.."

simulators=("$1" "$2")
# 用另一个前缀构建，Bundle ID 就和已装的 Sumfold 不同，不碰它的账单。
prefix=shots
bundle=$prefix.sumfold.Sumfold
derived=build/DerivedData-screenshots.noindex
output=$PWD/build/screenshots
build_args=(-project Sumfold.xcodeproj -scheme Sumfold-iOSScreenshots -derivedDataPath "$derived" -quiet
	"APP_BUNDLE_PREFIX=$prefix")

xcodebuild build-for-testing "${build_args[@]}" -destination 'generic/platform=iOS Simulator'

appearances=()
restore() {
	for i in "${!appearances[@]}"; do
		xcrun simctl uninstall "${simulators[$i]}" "$bundle"
		xcrun simctl uninstall "${simulators[$i]}" "$bundle.screenshots.xctrunner"
		xcrun simctl status_bar "${simulators[$i]}" clear
		xcrun simctl ui "${simulators[$i]}" appearance "${appearances[$i]}"
	done
}
trap restore EXIT

destinations=()
for simulator in "${simulators[@]}"; do
	xcrun simctl bootstatus "$simulator" -b >/dev/null
	appearances+=("$(xcrun simctl ui "$simulator" appearance)")
	xcrun simctl status_bar "$simulator" override --time 9:41 --dataNetwork wifi --wifiBars 3 \
		--cellularBars 4 --batteryState charged --batteryLevel 100
	destinations+=(-destination "platform=iOS Simulator,name=$simulator")
done

mkdir -p "$output"
# 不让 Xcode 复制模拟器，直接在指定的模拟器上跑。
TEST_RUNNER_SUMFOLD_SAMPLES=$PWD/Samples TEST_RUNNER_SUMFOLD_SCREENSHOTS=$output \
	xcodebuild test-without-building "${build_args[@]}" "${destinations[@]}" -parallel-testing-enabled NO

# 全部拍完才覆盖，中途失败时旧图不变。
cp "$output"/{ios-edit,ipad}-{zh,en}.png docs/images/
