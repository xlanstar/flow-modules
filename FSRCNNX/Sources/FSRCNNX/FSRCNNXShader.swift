import FlowModuleSDK

/// An FSRCNNX shader; `Catalog.swift` has them all.
struct FSRCNNXShader: Sendable {
    /// The GLSL file's name without `FSRCNNX_`.
    let name: String
    let model: String
    /// `//!WHEN`: it runs above this scale, in both axes.
    let minimumScale: Double
    /// Textures of `rgba16Float`.
    let scratchCount: Int
    /// The last kernel writes eight pixels a thread.
    let dispatches: [Dispatch]
}

extension DoublingNode {
    convenience init(shader: FSRCNNXShader, host: ModuleHost, bandCount: Int? = nil) {
        self.init(
            name: shader.name, hook: .plane(.luma), scratchCount: shader.scratchCount, dispatches: shader.dispatches,
            minimumScale: shader.minimumScale, host: host, bandCount: bandCount
        )
    }
}
