import FlowModuleSDK
import Metal

/// Doubles the picture at a hook, the luma plane or R, G, and B, with a network that reads and writes only that.
final class DoublingNode: Metal4ShaderNode {
    let descriptor: NodeDescriptor
    private let pixelFormat: TextureFormat
    private let scratchCount: Int
    private let minimumScale: Double
    private let host: ModuleHost
    private let dispatches: DispatchList

    /// `scratchCount`: textures of `rgba16Float`. It runs where the output is over `minimumScale` times as large as the
    /// picture on both axes.
    init(
        name: String, hook: Hook, scratchCount: Int, dispatches: [Dispatch], minimumScale: Double, host: ModuleHost, bandCount: Int? = nil
    ) {
        pixelFormat = hook == .plane(.luma) ? .r16Float : .rgba16Float
        self.scratchCount = scratchCount
        self.minimumScale = minimumScale
        self.host = host
        self.dispatches = DispatchList(dispatches, bandCount: bandCount)
        descriptor = NodeDescriptor(id: host.componentID(name), hook: hook)
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let (size, scaled) = (input.size, context.scaledSize)
        guard Double(scaled.width) / Double(size.width) > minimumScale, Double(scaled.height) / Double(size.height) > minimumScale else {
            throw ModuleError(.failed, "no upscaling needed")
        }
        let output = PixelSize(width: size.width * 2, height: size.height * 2)
        // Metal's largest texture before Apple10.
        guard max(output.width, output.height) <= 16384 else { throw ModuleError(.failed, "the picture is too large") }
        return NodeTextures(
            output: NodeSpec(size: output, pixelFormat: pixelFormat, offset: input.offset),
            scratch: dispatches.scratch(Array(repeating: .rgba16Float, count: scratchCount), for: size)
        )
    }

    func prepare(device: any MTLDevice) throws {
        try dispatches.prepare(device: device, host: host)
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        dispatches.encode(encoder, pass: pass)
    }
}
