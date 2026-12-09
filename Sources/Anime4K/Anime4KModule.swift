public import FlowModuleSDK

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(Anime4KModule.self, host: host, module: module, error: error)
}

/// Registers a node per shader of a mode, one per hook for a shader at two, in the mode's order: modules' nodes at a hook
/// run in registration order, as mpv runs `glsl-shaders`.
final class Anime4KModule: FlowModule {
    static let id = "dev.lanstar.anime4k"
    static let uses: Set<Capability> = [.displayNode, .displayNodeMetal4]
    /// Until the module lets the user choose one.
    static let mode = "A (HQ)"

    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        let library = ShaderLibrary { [host] in try host.resourcesDirectory() }
        for node in try Self.nodes(mode: Self.mode, library: library) {
            try components.register(node)
        }
    }

    static func nodes(mode name: String, library: ShaderLibrary) throws -> [Anime4KShaderNode] {
        guard let mode = Anime4KMode.official.first(where: { $0.name == name }) else { throw ModuleError(.failed, "no mode \(name)") }
        return try mode.shaders.flatMap { name in
            guard let shader = Anime4KShader.named(name) else { throw ModuleError(.failed, "no shader \(name)") }
            let hooks = shader.passes.map(\.hook).reduce(into: [Anime4KHook]()) { hooks, hook in
                if !hooks.contains(hook) { hooks.append(hook) }
            }
            return hooks.map { Anime4KShaderNode(shader: shader, hook: $0, library: library) }
        }
    }
}
