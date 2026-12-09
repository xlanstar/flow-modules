// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Anime4K",
    platforms: [.macOS(.v26)],
    products: [
        // `scripts/build.sh` packs it with flowmodule.json and Anime4K.metallib into a .flowmodule.
        .library(name: "Anime4K", type: .dynamic, targets: ["Anime4K"]),
    ],
    dependencies: [
        // Until flow-module-sdk is released with display nodes.
        .package(path: "../flow/Packages/ModuleSDK"),
    ],
    targets: [
        .target(name: "Anime4K", dependencies: [.product(name: "FlowModuleSDK", package: "ModuleSDK")]),
        .plugin(name: "MetalLibraryPlugin", capability: .buildTool()),
        // Counts heap allocations, for the Render thread's rule.
        .target(name: "MallocCounter", path: "Tests/MallocCounter"),
        // Shaders/*.metal into the tests' Anime4K.metallib, as scripts/build.sh does for the module.
        .testTarget(
            name: "Anime4KTests",
            dependencies: [
                "Anime4K", "MallocCounter",
                .product(name: "FlowModuleABI", package: "ModuleSDK"),
                .product(name: "FlowModuleSDKTesting", package: "ModuleSDK"),
            ],
            plugins: ["MetalLibraryPlugin"]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where [.regular, .test].contains(target.type) && target.name != "MallocCounter" {
    target.swiftSettings = (target.swiftSettings ?? []) + [
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .treatAllWarnings(as: .error),
    ]
}
