import FlowModuleSDK
import Metal

/// An ArtCNN shader; `Catalog.swift` has them all.
struct ArtCNNShader: Sendable {
    /// The GLSL file's name without `ArtCNN_`.
    let name: String
    let quality: String
    let variant: String
    /// Textures of `rgba16Float`.
    let scratchCount: Int
    /// `DispatchList`'s.
    let margin: Int
    /// The last kernel writes four pixels a thread.
    let dispatches: [Dispatch]
}

/// Doubles the luma plane.
final class ArtCNNNode: Metal4ShaderNode {
    let descriptor: NodeDescriptor
    private let shader: ArtCNNShader
    private let host: ModuleHost
    private let dispatches: DispatchList

    init(shader: ArtCNNShader, host: ModuleHost, bandCount: Int? = nil) {
        self.shader = shader
        self.host = host
        dispatches = DispatchList(shader.dispatches, margin: shader.margin, bandCount: bandCount)
        descriptor = NodeDescriptor(id: host.componentID(shader.name), hook: .plane(.luma))
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let (size, scaled) = (input.size, context.scaledSize)
        // `//!WHEN`
        guard Double(scaled.width) / Double(size.width) > 1.3, Double(scaled.height) / Double(size.height) > 1.3 else {
            throw ModuleError(.failed, "no upscaling needed")
        }
        let output = PixelSize(width: size.width * 2, height: size.height * 2)
        // Metal's largest texture before Apple10.
        guard max(output.width, output.height) <= 16384 else { throw ModuleError(.failed, "the picture is too large") }
        return NodeTextures(
            output: NodeSpec(size: output, pixelFormat: .r16Float, offset: input.offset),
            scratch: dispatches.scratch(Array(repeating: .rgba16Float, count: shader.scratchCount), for: size)
        )
    }

    func prepare(device: any MTLDevice) throws {
        try dispatches.prepare(device: device, host: host)
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        dispatches.encode(encoder, pass: pass)
    }
}
