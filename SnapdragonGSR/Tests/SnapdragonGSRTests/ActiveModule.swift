@testable import SnapdragonGSR
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation

/// The module activated in a fake Flow.
@MainActor
struct ActiveModule {
    static let id = "dev.lanstar.snapdragon-gsr"

    let host: TestHost
    let sgsr: TestNodeType
    let quickSRNet: TestNodeType

    init() throws {
        host = try TestHost(SnapdragonGSRModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        guard let sgsr = host.nodeType("sgsr"), let quickSRNet = host.nodeType("quicksrnet") else {
            throw ModuleError(.failed, "no node type")
        }
        self.sgsr = sgsr
        self.quickSRNet = quickSRNet
    }

    /// The node of an entry of Snapdragon GSR; the defaults without parameters.
    func node(_ variant: SGSRNode.Variant, sharpness: Double = 2, threshold: Double = 8) throws -> TestDisplayNode {
        let nodes = try sgsr.make(["variant": .string(variant.rawValue), "sharpness": .double(sharpness), "threshold": .double(threshold)])
        guard let node = nodes.first, nodes.count == 1 else { throw ModuleError(.failed, "\(nodes.count) nodes") }
        return node
    }

    /// The node of a network, among those of an entry of its model.
    func node(_ shader: QuickSRNetShader) throws -> TestDisplayNode {
        let node = try quickSRNet.make(["model": .string(shader.model)]).first { $0.id == "\(Self.id).quicksrnet_\(shader.name)" }
        guard let node else { throw ModuleError(.failed, "no node of \(shader.name)") }
        return node
    }
}
