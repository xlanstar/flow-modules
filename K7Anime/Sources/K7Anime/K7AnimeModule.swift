public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(K7AnimeModule.self, host: host, module: module, error: error)
}

final class K7AnimeModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(K7AnimeUpscaleType(host: host))
    }
}

/// One of k7_modernAnime's shaders.
struct K7AnimeUpscaleType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("upscale") }
    var title: String { "k7 Anime" }
    var parameters: [NodeParameter] {
        [NodeParameter(name: "variant", title: "Variant", kind: .choice(["Standard", "DT"]), defaultValue: .string("Standard"))]
    }

    // No `update`: another variant is another shader.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let shader = K7AnimeShader.all.first { .string($0.variant) == arguments["variant"] }
        guard let shader else { throw ModuleError(.failed, "no such variant") }
        return [DoublingNode(shader: shader, host: host)]
    }
}
