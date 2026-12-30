public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(NNEDI3Module.self, host: host, module: module, error: error)
}

final class NNEDI3Module: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(NNEDI3UpscaleType(host: host))
    }
}

/// One of NNEDI3's networks.
struct NNEDI3UpscaleType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("upscale") }
    var title: String { "NNEDI3" }
    var parameters: [NodeParameter] {
        [
            NodeParameter(name: "neurons", title: "Neurons", kind: .choice(NNEDI3Network.neuronCounts), defaultValue: .string("32")),
            NodeParameter(name: "window", title: "Window", kind: .choice(NNEDI3Network.windows), defaultValue: .string("8x4")),
        ]
    }

    // No `update`: other arguments are another network.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let network = NNEDI3Network.all.first { .string($0.neurons) == arguments["neurons"] && .string($0.window) == arguments["window"] }
        guard let network else { throw ModuleError(.failed, "no such network") }
        return [NNEDI3Node(network: network, host: host)]
    }
}
