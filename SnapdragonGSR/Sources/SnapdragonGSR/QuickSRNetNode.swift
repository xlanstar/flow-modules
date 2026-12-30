import FlowModuleSDK
import Metal

/// A QuickSRNet network; `Catalog.swift` has them all.
struct QuickSRNetShader: Sendable {
    /// The GLSL file's name without `QCOM_quicksrnet_`.
    let name: String
    let model: String
    let scale: Int
    /// `//!WHEN`: runs if both axes are scaled by more.
    let threshold: Double
    /// Textures of `rgba16Float`.
    let scratchCount: Int
    let dispatches: [Dispatch]
}

/// Upscales the picture by the network's scale.
final class QuickSRNetNode: Metal4ShaderNode {
    let descriptor: NodeDescriptor
    private let shader: QuickSRNetShader
    /// The threshold of the model's next larger scale, which runs above it.
    private let limit: Double
    private let host: ModuleHost
    private let dispatches: DispatchList

    /// `bandCount`: other than what pays, for tests.
    static func nodes(host: ModuleHost, bandCount: Int? = nil, where includes: (QuickSRNetShader) -> Bool) -> [QuickSRNetNode] {
        QuickSRNetShader.all.filter(includes).map { shader in
            let larger = QuickSRNetShader.all.filter { $0.model == shader.model && $0.scale > shader.scale }
            return QuickSRNetNode(shader: shader, limit: larger.map(\.threshold).min() ?? .infinity, host: host, bandCount: bandCount)
        }
    }

    private init(shader: QuickSRNetShader, limit: Double, host: ModuleHost, bandCount: Int?) {
        self.shader = shader
        self.limit = limit
        self.host = host
        dispatches = DispatchList(shader.dispatches, bandCount: bandCount)
        descriptor = NodeDescriptor(id: host.componentID("quicksrnet_\(shader.name)"), hook: .main)
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let (size, scaled) = (input.size, context.scaledSize)
        let scale = min(Double(scaled.width) / Double(size.width), Double(scaled.height) / Double(size.height))
        guard scale > shader.threshold else { throw ModuleError(.failed, "less upscaling needed") }
        guard scale <= limit else { throw ModuleError(.failed, "more upscaling needed") }
        let output = PixelSize(width: size.width * shader.scale, height: size.height * shader.scale)
        // Metal's largest texture before Apple10.
        guard max(output.width, output.height) <= 16384 else { throw ModuleError(.failed, "the picture is too large") }
        return NodeTextures(
            output: NodeSpec(size: output, pixelFormat: .rgba16Float, offset: input.offset),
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
