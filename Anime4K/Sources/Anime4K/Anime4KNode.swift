import FlowModuleSDK
import Metal

/// An `Anime4KShader` as one node.
final class Anime4KNode: Metal4ShaderNode {
    let descriptor: NodeDescriptor
    private let shader: Anime4KShader
    private let host: ModuleHost
    private let dispatches: DispatchList

    init(shader: Anime4KShader, host: ModuleHost, bandCount: Int? = nil) {
        self.shader = shader
        self.host = host
        dispatches = DispatchList(shader.dispatches, margin: shader.margin, bandCount: bandCount)
        descriptor = NodeDescriptor(
            id: host.componentID(shader.id), hook: shader.hook, bindings: shader.binding.map { [$0] } ?? [], savedTexture: shader.savedTexture
        )
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let size = try shader.output.size(input: input.size, native: context.nativeSize, scaled: context.scaledSize)
        return NodeTextures(
            output: NodeSpec(size: size, pixelFormat: shader.outputFormat, offset: input.offset),
            scratch: dispatches.scratch(shader.scratch, for: input.size)
        )
    }

    func prepare(device: any MTLDevice) throws {
        try dispatches.prepare(device: device, host: host)
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        dispatches.encode(encoder, pass: pass)
    }
}
