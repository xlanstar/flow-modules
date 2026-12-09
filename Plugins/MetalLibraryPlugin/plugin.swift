import Foundation
import PackagePlugin

/// Compiles Shaders/*.metal into `Anime4K.metallib`, bundled as a resource of the target (the tests). Flow's own
/// MetalLibraryPlugin is not part of the SDK, so the module carries this smaller copy.
@main
struct MetalLibraryPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let shaders = context.package.directoryURL.appending(path: "Shaders")
        let files = try FileManager.default.subpathsOfDirectory(atPath: shaders.path).sorted().map { shaders.appending(path: $0) }
        let sources = files.filter { $0.pathExtension == "metal" }
        let headers = files.filter { $0.pathExtension == "h" }
        let work = context.pluginWorkDirectoryURL
        let output = work.appending(path: "Anime4K.metallib")
        let arguments = [
            "metal", "-std=metal4.0", "-Werror",
            // The default module cache lives outside the plugin sandbox.
            "-fmodules-cache-path=\(work.appending(path: "ModuleCache").path)",
            "-I", shaders.appending(path: "Include").path,
            "-o", output.path,
        ] + sources.map(\.path)
        return [.buildCommand(
            displayName: "Compiling Anime4K.metallib for \(target.name)",
            executable: URL(filePath: "/usr/bin/xcrun"),
            arguments: arguments,
            inputFiles: sources + headers,
            outputFiles: [output]
        )]
    }
}
