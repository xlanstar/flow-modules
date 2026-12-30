public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(SnapdragonGSRModule.self, host: host, module: module, error: error)
}

final class SnapdragonGSRModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(SGSRType(host: host))
        try components.register(QuickSRNetType(host: host))
    }
}

/// Snapdragon GSR 1.
struct SGSRType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("sgsr") }
    var title: String { "Snapdragon GSR" }
    var parameters: [NodeParameter] {
        [
            NodeParameter(name: "variant", title: "Variant", kind: .choice(SGSRNode.Variant.allCases.map(\.rawValue)), defaultValue: .string("RGB")),
            NodeParameter(name: "sharpness", title: "Sharpness", kind: .number(1...8, isInteger: false), defaultValue: .double(2)),
            // In steps of 8 bits.
            NodeParameter(name: "threshold", title: "Edge Threshold", kind: .number(0...32, isInteger: false), defaultValue: .double(8)),
        ]
    }

    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        try [SGSRNode(variant: SGSRNode.Variant(arguments), host: host)]
    }

    /// The variants run at different hooks.
    func update(_ nodes: [any RenderNode], with arguments: [String: PropertyValue]) -> Bool {
        guard let node = nodes.first as? SGSRNode, let variant = try? SGSRNode.Variant(arguments) else { return false }
        return node.variant == variant
    }
}

/// One of the QuickSRNet models, at the scale the output needs.
struct QuickSRNetType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("quicksrnet") }
    var title: String { "QuickSRNet" }
    var parameters: [NodeParameter] {
        [NodeParameter(name: "model", title: "Model", kind: .choice(["Small", "Medium"]), defaultValue: .string("Small"))]
    }

    // A node for each scale, of which one runs, as Flow prepares only that. No `update`: another model is other shaders.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let nodes = QuickSRNetNode.nodes(host: host) { .string($0.model) == arguments["model"] }
        guard !nodes.isEmpty else { throw ModuleError(.failed, "no such model") }
        return nodes
    }
}
