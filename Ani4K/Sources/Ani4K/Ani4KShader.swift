import FlowModuleSDK

/// One of Sirosky's ArtCNN shaders; `Catalog.swift` has them all.
struct Ani4KShader: Sendable {
    /// The GLSL file's name up to `_ArtCNN`.
    let name: String
    let model: String
    /// Textures of `rgba16Float`.
    let scratchCount: Int
    /// The last kernel writes four pixels a thread.
    let dispatches: [Dispatch]
}

extension DoublingNode {
    convenience init(shader: Ani4KShader, host: ModuleHost, bandCount: Int? = nil) {
        self.init(
            name: shader.name, hook: .plane(.luma), scratchCount: shader.scratchCount, dispatches: shader.dispatches,
            minimumScale: 1.2, // `//!WHEN` in mpv_PlayKit; the author's files have none.
            host: host, bandCount: bandCount
        )
    }
}
