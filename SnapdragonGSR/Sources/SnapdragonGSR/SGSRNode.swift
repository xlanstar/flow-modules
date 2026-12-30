import FlowModuleSDK
import Metal

/// Upscales to the output's size in one pass. At `main` and `plane(luma)`, as in mpv, where the picture has its own transfer
/// function; at `scale` it would be in sigmoid light, which the edge threshold is not made for.
final class SGSRNode: Metal4ShaderNode {
    enum Variant: String, CaseIterable {
        /// Sharpens R, G, and B alike, by G.
        case rgb = "RGB"
        case luma = "Luma"

        init(_ arguments: [String: PropertyValue]) throws {
            guard case .string(let name)? = arguments["variant"], let variant = Self(rawValue: name) else {
                throw ModuleError(.failed, "no such variant")
            }
            self = variant
        }
    }

    let variant: Variant
    let descriptor: NodeDescriptor
    private let host: ModuleHost
    private let kernel: Metal4ComputeKernel

    init(variant: Variant, host: ModuleHost) {
        self.variant = variant
        self.host = host
        let name = variant == .rgb ? "sgsr_rgb" : "sgsr_luma"
        kernel = Metal4ComputeKernel(function: name, textures: 2, buffers: 1)
        descriptor = NodeDescriptor(id: host.componentID(name), hook: variant == .rgb ? .main : .plane(.luma))
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let (size, scaled) = (input.size, context.scaledSize)
        // `//!WHEN`
        guard scaled.width > size.width, scaled.height > size.height else { throw ModuleError(.failed, "no upscaling needed") }
        return NodeTextures(
            output: NodeSpec(size: scaled, pixelFormat: variant == .rgb ? .rgba16Float : .r16Float, offset: input.offset),
            state: SGSRSettings(context.arguments)
        )
    }

    func prepare(device: any MTLDevice) throws {
        try kernel.prepare(device: device, library: host.makeShaderLibrary(device: device))
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        let settings = pass.state as? SGSRSettings ?? .default
        pass.storeUniform(SGSRUniforms(sharpness: settings.sharpness, threshold: settings.threshold, multiplier: pass.input.multiplier), at: 0)
        kernel.dispatch(encoder, size: pass.output) { table in
            table.setAddress(pass.uniformAddress, index: 0)
            table.setTexture(pass.input.texture.gpuResourceID, index: 0)
            table.setTexture(pass.output.gpuResourceID, index: 1)
        }
    }
}

/// An entry's parameters, as the shader takes them.
final class SGSRSettings: Sendable {
    static let `default` = SGSRSettings([:])

    let sharpness: Float
    let threshold: Float

    init(_ arguments: [String: PropertyValue]) {
        sharpness = Float(arguments["sharpness"]?.double ?? 2)
        threshold = Float(arguments["threshold"]?.double ?? 8) / 255
    }
}

/// `Uniforms` of SGSR.metal.
private struct SGSRUniforms {
    let sharpness: Float
    let threshold: Float
    let multiplier: Float
}
