@testable import NNEDI3
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation

/// The module activated in a fake Flow.
@MainActor
struct ActiveModule {
    static let id = "dev.lanstar.nnedi3"

    let host: TestHost
    let type: TestNodeType

    init() throws {
        host = try TestHost(NNEDI3Module.self, resources: Bundle.module.resourceURL)
        try host.activate()
        guard let type = host.nodeType("upscale") else { throw ModuleError(.failed, "no node type") }
        self.type = type
    }

    /// The node of an entry.
    func node(_ network: NNEDI3Network) throws -> TestDisplayNode {
        let nodes = try type.make(["neurons": .string(network.neurons), "window": .string(network.window)])
        guard let node = nodes.first, nodes.count == 1 else { throw ModuleError(.failed, "\(nodes.count) nodes") }
        return node
    }
}
