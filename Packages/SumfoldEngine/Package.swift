// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "SumfoldEngine",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "SumfoldEngine", targets: ["SumfoldEngine"]),
        .library(name: "SumfoldLibrary", targets: ["SumfoldLibrary"]),
    ],
    targets: [
        .target(name: "SumfoldEngine"),
        // 磁盘上的账单库：扫描、文件夹汇总、文件操作和监听，不含 UI。
        .target(
            name: "SumfoldLibrary",
            dependencies: ["SumfoldEngine"],
            resources: [.copy("BuiltInRates.json")]
        ),
        .testTarget(
            name: "SumfoldEngineTests",
            dependencies: ["SumfoldEngine"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "SumfoldLibraryTests",
            dependencies: ["SumfoldLibrary", "SumfoldEngine"]
        ),
        // docs/prd.md 5.12 的耗时预算，只有 release 构建下才有意义，用 `make bench` 运行。
        .testTarget(
            name: "SumfoldEngineBenchmarks",
            dependencies: ["SumfoldEngine", "SumfoldLibrary"]
        ),
    ]
)
