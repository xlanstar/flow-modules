@testable import Ani4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation

/// The module activated in a fake Flow.
@MainActor
struct ActiveModule {
    static let id = "dev.lanstar.ani4k"

    let host: TestHost
    let type: TestNodeType

    init() throws {
        host = try TestHost(Ani4KModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        guard let type = host.nodeType("upscale") else { throw ModuleError(.failed, "no node type") }
        self.type = type
    }

    /// The node of an entry.
    func node(_ shader: Ani4KShader) throws -> TestDisplayNode {
        let nodes = try type.make(["model": .string(shader.model)])
        guard let node = nodes.first, nodes.count == 1 else { throw ModuleError(.failed, "\(nodes.count) nodes") }
        return node
    }
}
