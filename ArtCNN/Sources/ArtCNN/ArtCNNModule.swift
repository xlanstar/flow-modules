public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(ArtCNNModule.self, host: host, module: module, error: error)
}

final class ArtCNNModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(ArtCNNUpscaleType(host: host))
    }
}

/// One of ArtCNN's shaders.
struct ArtCNNUpscaleType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("upscale") }
    var title: String { "ArtCNN" }
    var parameters: [NodeParameter] {
        [
            NodeParameter(name: "quality", title: "Quality", kind: .choice(["HQ", "Fast"]), defaultValue: .string("Fast")),
            NodeParameter(name: "variant", title: "Variant", kind: .choice(["Neutral", "Denoise + Sharpen", "Denoise + Soften"]), defaultValue: .string("Neutral")),
        ]
    }

    // No `update`: other arguments are another shader.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let shader = ArtCNNShader.all.first { .string($0.quality) == arguments["quality"] && .string($0.variant) == arguments["variant"] }
        guard let shader else { throw ModuleError(.failed, "no such shader") }
        return [DoublingNode(shader: shader, host: host)]
    }
}
