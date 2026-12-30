import FlowModuleSDK

/// An ArtCNN shader; `Catalog.swift` has them all.
struct ArtCNNShader: Sendable {
    /// The GLSL file's name without `ArtCNN_`.
    let name: String
    let quality: String
    let variant: String
    /// Textures of `rgba16Float`.
    let scratchCount: Int
    /// The last kernel writes four pixels a thread.
    let dispatches: [Dispatch]
}

extension DoublingNode {
    convenience init(shader: ArtCNNShader, host: ModuleHost, bandCount: Int? = nil) {
        self.init(
            name: shader.name, hook: .plane(.luma), scratchCount: shader.scratchCount, dispatches: shader.dispatches,
            minimumScale: 1.3, // `//!WHEN`
            host: host, bandCount: bandCount
        )
    }
}
