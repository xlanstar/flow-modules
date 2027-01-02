// swift-tools-version: 6.2
import PackageDescription

// FLOW_SDK=<Flow checkout>/Packages/ModuleSDK builds against that checkout instead of the released SDK. SwiftPM names a
// local package after its folder.
let sdkPath = Context.environment["FLOW_SDK"].flatMap { $0.isEmpty ? nil : $0 }
let sdk: Package.Dependency = if let sdkPath {
    .package(path: sdkPath)
} else {
    .package(url: "https://github.com/xlanstar/flow-module-sdk", from: "0.4.0")
}
let sdkName = sdkPath?.split(separator: "/").last.map(String.init) ?? "flow-module-sdk"
// Names the SDK after the module's id: Flow loads other Swift modules too, each with its own copy of it.
let flowModuleSDK = Target.Dependency.product(
    name: "FlowModuleSDK", package: sdkName, moduleAliases: ["FlowModuleSDK": "FlowModuleSDK_dev_lanstar_fsrcnnx"]
)

let package = Package(
    name: "FSRCNNX",
    platforms: [.macOS(.v26)],
    products: [
        // `flow-module build` packs it with flowmodule.json and FSRCNNX.metallib into a .flowmodule.
        .library(name: "FSRCNNX", type: .dynamic, targets: ["FSRCNNX"]),
    ],
    dependencies: [sdk],
    targets: [
        .target(
            name: "FSRCNNX",
            dependencies: [flowModuleSDK],
            // FlowMetalLibrary compiles Shaders/*.metal into FSRCNNX.metallib; SwiftPM must not compile them too.
            exclude: ["Shaders"],
            plugins: [.plugin(name: "FlowMetalLibrary", package: sdkName)]
        ),
        .testTarget(name: "FSRCNNXTests", dependencies: ["FSRCNNX", .product(name: "FlowModuleSDKTesting", package: sdkName)]),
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
