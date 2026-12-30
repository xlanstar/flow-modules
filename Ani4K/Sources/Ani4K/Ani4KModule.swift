public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(Ani4KModule.self, host: host, module: module, error: error)
}

final class Ani4KModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(Ani4KUpscaleType(host: host))
    }
}

/// One of the shaders.
struct Ani4KUpscaleType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("upscale") }
    var title: String { "Ani4K & AniSD" }
    var parameters: [NodeParameter] {
        [NodeParameter(name: "model", title: "Model", kind: .choice(["Ani4K v2", "AniSD"]), defaultValue: .string("Ani4K v2"))]
    }

    // No `update`: other arguments are another shader.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        guard let shader = Ani4KShader.all.first(where: { .string($0.model) == arguments["model"] }) else {
            throw ModuleError(.failed, "no such shader")
        }
        return [DoublingNode(shader: shader, host: host)]
    }
}
