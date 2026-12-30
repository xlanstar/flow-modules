public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(FSRCNNXModule.self, host: host, module: module, error: error)
}

final class FSRCNNXModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(FSRCNNXUpscaleType(host: host))
    }
}

/// One of FSRCNNX's shaders. One parameter, as each quality has its own variants.
struct FSRCNNXUpscaleType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("upscale") }
    var title: String { "FSRCNNX" }
    var parameters: [NodeParameter] {
        [NodeParameter(name: "model", title: "Model", kind: .choice(FSRCNNXShader.all.map(\.model)), defaultValue: .string("Fast"))]
    }

    // No `update`: another argument is another shader.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let shader = FSRCNNXShader.all.first { .string($0.model) == arguments["model"] }
        guard let shader else { throw ModuleError(.failed, "no such shader") }
        return [DoublingNode(shader: shader, host: host)]
    }
}
