// swift-tools-version: 6.4
import PackageDescription

/// 和 app target 的并发设置一致，否则同一段 async 代码在两边的执行位置不同。
let swiftSettings: [SwiftSetting] = [
    "NonisolatedNonsendingByDefault", "InferIsolatedConformances", "MemberImportVisibility",
].map { .enableUpcomingFeature($0) }

let package = Package(
    name: "SumfoldCore",
    platforms: [.macOS(.v27), .iOS(.v27)],
    products: [
        .library(name: "SumfoldCore", targets: ["SumfoldCore"]),
        .library(name: "SumfoldLibrary", targets: ["SumfoldLibrary"]),
    ],
    targets: [
        .target(name: "SumfoldCore", swiftSettings: swiftSettings),
        .target(
            name: "SumfoldLibrary",
            dependencies: ["SumfoldCore"],
            resources: [.copy("BuiltInRates.json")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "SumfoldCoreTests",
            dependencies: ["SumfoldCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "SumfoldLibraryTests",
            dependencies: ["SumfoldLibrary", "SumfoldCore"],
            swiftSettings: swiftSettings
        ),
        // 用 `make bench` 在 Release 构建下验证耗时预算。
        .testTarget(
            name: "SumfoldCoreBenchmarks",
            dependencies: ["SumfoldCore", "SumfoldLibrary"],
            swiftSettings: swiftSettings
        ),
    ]
)
