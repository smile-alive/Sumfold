// swift-tools-version: 6.4
import PackageDescription

/// 和 app target 的并发设置一致，否则同一段 async 代码在两边的执行位置不同。
let swiftSettings: [SwiftSetting] = [
    "NonisolatedNonsendingByDefault", "InferIsolatedConformances", "MemberImportVisibility",
].map { .enableUpcomingFeature($0) }

let package = Package(
    name: "SumfoldEngine",
    platforms: [.macOS(.v27), .iOS(.v27)],
    products: [
        .library(name: "SumfoldEngine", targets: ["SumfoldEngine"]),
        .library(name: "SumfoldLibrary", targets: ["SumfoldLibrary"]),
    ],
    targets: [
        .target(name: "SumfoldEngine", swiftSettings: swiftSettings),
        .target(
            name: "SumfoldLibrary",
            dependencies: ["SumfoldEngine"],
            resources: [.copy("BuiltInRates.json")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "SumfoldEngineTests",
            dependencies: ["SumfoldEngine"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "SumfoldLibraryTests",
            dependencies: ["SumfoldLibrary", "SumfoldEngine"],
            swiftSettings: swiftSettings
        ),
        // 用 `make bench` 在 Release 构建下验证耗时预算。
        .testTarget(
            name: "SumfoldEngineBenchmarks",
            dependencies: ["SumfoldEngine", "SumfoldLibrary"],
            swiftSettings: swiftSettings
        ),
    ]
)
