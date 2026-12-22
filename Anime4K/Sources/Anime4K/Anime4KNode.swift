import FlowModuleSDK
import Metal

/// An `Anime4KShader` as one node: a dispatch per kernel, with scratch textures between them.
final class Anime4KNode: Metal4ShaderNode {
    let descriptor: NodeDescriptor
    private let shader: Anime4KShader
    private let host: ModuleHost
    private let kernels: [Metal4ComputeKernel]

    init(shader: Anime4KShader, host: ModuleHost) {
        self.shader = shader
        self.host = host
        kernels = shader.dispatches.map { Metal4ComputeKernel(function: $0.function, textures: $0.textures.count) }
        descriptor = NodeDescriptor(
            id: host.componentID(shader.id), hook: shader.hook, bindings: shader.binding.map { [$0] } ?? [], savedTexture: shader.savedTexture
        )
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let size = try shader.output.size(input: input.size, source: context.sourceSize, scaled: context.scaledSize)
        return NodeTextures(
            output: NodeSpec(size: size, pixelFormat: shader.outputFormat, offset: input.offset),
            scratch: shader.scratch.map { ScratchTexture(size: input.size, format: $0) }
        )
    }

    func prepare(device: any MTLDevice) throws {
        for kernel in kernels {
            // Again for each kernel not made yet: Metal takes 0.1 ms, and nothing keeps the library.
            try kernel.prepare(device: device, library: host.makeShaderLibrary(device: device))
        }
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        // Not `for … in`, whose iterator allocates in debug builds.
        var index = 0
        while index < kernels.count {
            defer { index += 1 }
            // Each dispatch reads what the one before it wrote.
            if index > 0 { encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device) }
            // A thread per input pixel, of which the last kernel of an upscaler writes four; else per output pixel, as the
            // output may be a drawable of another size.
            let isPerOutput = if case .doubled = shader.output { false } else { index == kernels.count - 1 }
            let textures = shader.dispatches[index].textures
            kernels[index].dispatch(encoder, size: pass.texture(isPerOutput ? .output : .input)) { table in
                var index = 0
                while index < textures.count {
                    table.setTexture(pass.texture(textures[index]).gpuResourceID, index: index)
                    index += 1
                }
            }
        }
    }
}

extension Metal4NodePass {
    fileprivate func texture(_ texture: Anime4KTexture) -> any MTLTexture {
        switch texture {
        case .input: input.texture
        case .binding: bindings[0].texture
        case .scratch(let index): scratch[index]
        case .output: output
        }
    }
}
