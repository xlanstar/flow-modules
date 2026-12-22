package import FlowModuleSDK
package import Metal

/// An `Anime4KShader` as one node: a dispatch per kernel, with scratch textures between them.
package final class Anime4KNode: Metal4ShaderNode {
    package let descriptor: NodeDescriptor
    private let shader: Anime4KShader
    private let kernels: [Metal4ComputeKernel]
    private let makeLibrary: @Sendable (any MTLDevice) throws -> any MTLLibrary

    package init(shader: Anime4KShader, id: String, makeLibrary: @escaping @Sendable (any MTLDevice) throws -> any MTLLibrary) {
        self.shader = shader
        self.makeLibrary = makeLibrary
        kernels = shader.dispatches.map { Metal4ComputeKernel(function: $0.function, textures: $0.textures.count) }
        descriptor = NodeDescriptor(
            id: id, hook: shader.hook, bindings: shader.binding.map { [$0] } ?? [], savedTexture: shader.savedTexture
        )
    }

    package func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let original = shader.binding.flatMap { context.bindings[$0]?.size }
        let size = try shader.output.size(input: input.size, original: original, scaled: context.scaledSize)
        return NodeTextures(
            output: NodeSpec(size: size, pixelFormat: .rgba16Float, offset: input.offset),
            scratch: shader.scratch.map { ScratchTexture(size: input.size, format: $0) }
        )
    }

    package func prepare(device: any MTLDevice) throws {
        for kernel in kernels {
            // Again for each kernel not made yet: Metal takes 0.1 ms, and nothing keeps the library.
            try kernel.prepare(device: device, library: makeLibrary(device))
        }
    }

    package func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        encode(encoder) { texture in
            switch texture {
            case .input: pass.input.texture
            case .binding: pass.bindings[0].texture
            case .scratch(let index): pass.scratch[index]
            case .output: pass.output
            }
        }
    }

    /// Apart from `Metal4NodePass`, which only the SDK makes, for the benchmark.
    package func encode(_ encoder: any MTL4ComputeCommandEncoder, texture: (Anime4KTexture) -> any MTLTexture) {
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
            kernels[index].dispatch(encoder, size: texture(isPerOutput ? .output : .input)) { table in
                var index = 0
                while index < textures.count {
                    table.setTexture(texture(textures[index]).gpuResourceID, index: index)
                    index += 1
                }
            }
        }
    }
}
