public import FlowModuleSDK
import Metal

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(Anime4KModule.self, host: host, module: module, error: error)
}

final class Anime4KModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(Anime4KModeType(host: host))
    }
}

/// An official mode: its shaders' nodes, in the order of mpv's `glsl-shaders`.
struct Anime4KModeType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("mode") }
    var title: String { "Anime4K" }
    var parameters: [NodeParameter] {
        [
            NodeParameter(name: "mode", title: "Mode", kind: .choice(Self.choices(\.name)), defaultValue: .string("A")),
            NodeParameter(name: "quality", title: "Quality", kind: .choice(Self.choices(\.quality)), defaultValue: .string("HQ")),
        ]
    }

    // No `update`: other arguments are other nodes. Entries share no kernels: Metal caches the compiled code, and a
    // kernel's argument table is for one thread, while each player of Flow has a Render thread.
    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let mode = Anime4KMode.official.first { .string($0.name) == arguments["mode"] && .string($0.quality) == arguments["quality"] }
        guard let mode else { throw ModuleError(.failed, "no such mode") }
        return mode.nodes.map { shader in
            Anime4KNode(shader: shader, id: host.componentID(shader.id)) { [host] in try host.makeShaderLibrary(device: $0) }
        }
    }

    private static func choices(_ value: (Anime4KMode) -> String) -> [String] {
        Anime4KMode.official.map(value).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
