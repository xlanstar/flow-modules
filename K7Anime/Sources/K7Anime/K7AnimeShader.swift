import FlowModuleSDK

/// A k7_modernAnime shader; `Catalog.swift` has them all.
struct K7AnimeShader: Sendable {
    let variant: String
    /// `//!WHEN`: runs if both axes are scaled by more.
    let threshold: Double
    /// Textures of `rgba16Float`.
    let scratchCount: Int
    let dispatches: [Dispatch]
}

extension DoublingNode {
    convenience init(shader: K7AnimeShader, host: ModuleHost, bandCount: Int? = nil) {
        self.init(
            name: shader.variant, hook: .main, scratchCount: shader.scratchCount, dispatches: shader.dispatches,
            minimumScale: shader.threshold, host: host, bandCount: bandCount
        )
    }
}
