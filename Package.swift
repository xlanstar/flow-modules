// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Anime4K",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Anime4K", targets: ["Anime4K"]),
    ],
    targets: [
        // Shaders/*.metal into Anime4K.metallib at build time.
        .target(name: "Anime4K", plugins: ["MetalLibraryPlugin"]),
        .plugin(name: "MetalLibraryPlugin", capability: .buildTool()),
        .testTarget(name: "Anime4KTests", dependencies: ["Anime4K"]),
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
