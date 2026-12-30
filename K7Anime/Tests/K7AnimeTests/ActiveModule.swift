@testable import K7Anime
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation

/// The module activated in a fake Flow.
@MainActor
struct ActiveModule {
    static let id = "dev.lanstar.k7anime"

    let host: TestHost
    let type: TestNodeType

    init() throws {
        host = try TestHost(K7AnimeModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        guard let type = host.nodeType("upscale") else { throw ModuleError(.failed, "no node type") }
        self.type = type
    }

    /// The node of an entry.
    func node(_ shader: K7AnimeShader) throws -> TestDisplayNode {
        let nodes = try type.make(["variant": .string(shader.variant)])
        guard let node = nodes.first, nodes.count == 1 else { throw ModuleError(.failed, "\(nodes.count) nodes") }
        return node
    }
}
