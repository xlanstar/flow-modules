import FlowModuleSDK
import Metal

/// The pass of a node as kernels run in order, each reading what earlier ones wrote.
struct DispatchList: Sendable {
    private let dispatches: [Dispatch]
    private let kernels: [Metal4ComputeKernel]

    init(_ dispatches: [Dispatch]) {
        self.dispatches = dispatches
        kernels = dispatches.map { Metal4ComputeKernel(function: $0.function, textures: $0.textures.count, buffers: 1) }
    }

    func prepare(device: any MTLDevice, host: ModuleHost) throws {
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
            let textures = dispatches[index].textures
            kernels[index].dispatch(encoder, size: pass.texture(dispatches[index].grid)) { table in
                table.setAddress(pass.uniformAddress, index: 0)
                var index = 0
                while index < textures.count {
                    table.setTexture(pass.texture(textures[index]).gpuResourceID, index: index)
                    index += 1
                }
            }
        }
    }
}

/// One kernel, with its textures from index 0 on, and at buffer 0 the uniforms the node wrote for the pass.
struct Dispatch: Sendable {
    let function: String
    let textures: [PassTexture]
    /// A thread runs for each of its pixels.
    var grid = PassTexture.input
}

/// A texture of a `Metal4NodePass`.
enum PassTexture: Sendable {
    case input
    /// The first of `bindings`.
    case binding
    case scratch(Int)
    case output
}

extension Metal4NodePass {
    fileprivate func texture(_ texture: PassTexture) -> any MTLTexture {
        switch texture {
        case .input: input.texture
        case .binding: bindings[0].texture
        case .scratch(let index): scratch[index]
        case .output: output
        }
    }
}
