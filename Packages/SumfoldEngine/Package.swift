// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "SumfoldEngine",
    platforms: [.macOS(.v27), .iOS(.v27)],
    products: [
        .library(name: "SumfoldEngine", targets: ["SumfoldEngine"]),
        .library(name: "SumfoldLibrary", targets: ["SumfoldLibrary"]),
    ],
    targets: [
        .target(name: "SumfoldEngine"),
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
        // 用 `make bench` 在 Release 构建下验证耗时预算。
        .testTarget(
            name: "SumfoldEngineBenchmarks",
            dependencies: ["SumfoldEngine", "SumfoldLibrary"]
        ),
    ]
)
