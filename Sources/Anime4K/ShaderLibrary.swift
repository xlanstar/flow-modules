import FlowModuleSDK
import Foundation
import Metal
import Synchronization

/// `Anime4K.metallib` in the module's resources, loaded once per GPU for every node.
final class ShaderLibrary: Sendable {
    static let fileName = "Anime4K.metallib"

    private struct Loaded: @unchecked Sendable {
        let library: any MTLLibrary
    }

    private let directory: @Sendable () throws -> URL
    private let loaded = Mutex<Loaded?>(nil)

    /// `directory`: where the metallib is, e.g. `ModuleHost.resourcesDirectory()`.
    init(directory: @escaping @Sendable () throws -> URL) {
        self.directory = directory
    }

    /// The metallib's location; throws if it is missing.
    func url() throws -> URL {
        let url = try directory().appending(path: Self.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ModuleError(.failed, "\(Self.fileName) is missing") }
        return url
    }

    func function(_ name: String, device: any MTLDevice) throws -> any MTLFunction {
        let loaded = try loaded.withLock { loaded in
            if let loaded, loaded.library.device.registryID == device.registryID { return loaded }
            let made = try Loaded(library: device.makeLibrary(URL: url()))
            loaded = made
            return made
        }
        guard let function = loaded.library.makeFunction(name: name) else { throw ModuleError(.failed, "\(Self.fileName) has no \(name)") }
        return function
    }
}
