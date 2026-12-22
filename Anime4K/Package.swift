// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Anime4K",
    platforms: [.macOS(.v26)],
    products: [
        // `flow-module build` packs it with flowmodule.json and Anime4K.metallib into a .flowmodule.
        .library(name: "Anime4K", type: .dynamic, targets: ["Anime4K"]),
    ],
    dependencies: [
        // A symlink to Flow's Packages/ModuleSDK until flow-module-sdk is released with scratch textures.
        .package(path: "Dependencies/flow-module-sdk"),
    ],
    targets: [
        // FlowModuleShaders: Shaders/*.metal into Anime4K.metallib.
        .target(
            name: "Anime4K",
            dependencies: [.product(name: "FlowModuleSDK", package: "flow-module-sdk")],
            plugins: [.plugin(name: "FlowModuleShaders", package: "flow-module-sdk")]
        ),
        .testTarget(name: "Anime4KTests", dependencies: ["Anime4K", .product(name: "FlowModuleSDKTesting", package: "flow-module-sdk")]),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where [.regular, .test].contains(target.type) {
    target.swiftSettings = (target.swiftSettings ?? []) + [
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .treatAllWarnings(as: .error),
    ]
}
