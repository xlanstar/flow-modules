import CoreGraphics
import FlowModuleSDK
import Metal
import Synchronization

/// One pass of an Anime4K shader, at its `//!HOOK`: what it saves under another name and later passes bind is named
/// after the module and the shader, so that other shaders, the user's included, do not collide with it.
final class Anime4KPassNode: Metal4ShaderNode {
    // @unchecked Sendable: the argument table is used only on the Render thread.
    private struct Kernel: @unchecked Sendable {
        let state: any MTLComputePipelineState
        let table: any MTL4ArgumentTable
    }

    let descriptor: NodeDescriptor
    private let shader: Anime4KShader
    private let pass: Anime4KPass
    private let library: ShaderLibrary
    /// Each texture the kernel reads, in order: the input (`nil`) or `Metal4NodePass.bindings[index]`.
    private let sources: [Int?]
    /// `NodeDescriptor.bindings` by the shader's names.
    private let bound: [String: String]
    private let kernel = Mutex<Kernel?>(nil)

    init(shader: Anime4KShader, pass index: Int, library: ShaderLibrary) {
        let pass = shader.passes[index]
        let name = shader.name.replacing("Anime4K_", with: "", maxReplacements: 1)
        let textures = Set(shader.passes.map(\.save))
        // NATIVE and OUTPUT are Flow's; only what the shader saves is its own.
        func global(_ texture: String) -> String {
            textures.contains(texture) ? "\(Anime4KModule.id).\(name).\(texture)" : texture
        }
        var bindings: [String] = []
        var bound: [String: String] = [:]
        func bind(_ texture: String) -> Int {
            bound[texture] = global(texture)
            if let index = bindings.firstIndex(of: global(texture)) { return index }
            bindings.append(global(texture))
            return bindings.count - 1
        }
        sources = pass.reads.map { Self.isHooked($0, at: pass.hook) ? nil : bind($0) }
        // Bound only for their sizes, which `configure` reads in the context.
        for texture in [shader.condition?.texture, pass.size.texture].compactMap(\.self)
        where !Self.isHooked(texture, at: pass.hook) && texture != "OUTPUT" {
            _ = bind(texture)
        }
        descriptor = NodeDescriptor(
            id: "\(Anime4KModule.id).\(name).\(index)",
            hook: pass.hook == .main ? .main : .preKernel,
            readsInput: sources.contains(nil),
            bindings: bindings,
            savedTexture: Self.isHooked(pass.save, at: pass.hook) ? nil : global(pass.save)
        )
        self.bound = bound
        self.shader = shader
        self.pass = pass
        self.library = library
    }

    /// Whether `texture` is the picture at `hook`, which the node reads as its input and replaces by saving it.
    private static func isHooked(_ texture: String, at hook: Anime4KHook) -> Bool {
        texture == "HOOKED" || hook == .main && texture == "MAIN"
    }

    /// `//!WHEN`, `//!WIDTH`, and `//!HEIGHT`, as mpv evaluates them.
    func configure(input: NodeSpec, context: NodeContext) throws -> NodeSpec {
        _ = try library.url()
        func size(of texture: String) throws -> PixelSize {
            if Self.isHooked(texture, at: pass.hook) { return input.size }
            if texture == "OUTPUT" { return context.scaledSize }
            guard let spec = bound[texture].flatMap({ context.bindings[$0] }) else { throw ModuleError(.failed, "no size of \(texture)") }
            return spec.size
        }
        if let condition = shader.condition {
            let texture = try size(of: condition.texture)
            let output = context.scaledSize
            guard condition.holds(
                output: CGSize(width: output.width, height: output.height),
                texture: CGSize(width: texture.width, height: texture.height)
            ) else { throw ModuleError(.failed, "//!WHEN is false") }
        }
        let base = try size(of: pass.size.texture)
        let size = PixelSize(
            width: Int((Double(base.width) * pass.size.scale).rounded()),
            height: Int((Double(base.height) * pass.size.scale).rounded())
        )
        // As libplacebo: a saved texture sits where the source does, a replaced picture where it was.
        return NodeSpec(size: size, pixelFormat: .rgba16Float, offset: descriptor.savedTexture == nil ? input.offset : .zero)
    }

    func prepare(device: any MTLDevice) throws {
        if let made = kernel.withLock({ $0 }) {
            guard made.state.device.registryID == device.registryID else { throw ModuleError(.failed, "prepared for another GPU") }
            return
        }
        // Outside the lock: `encode` takes it on the Render thread.
        let function = try library.function(pass.function, device: device)
        let tableDescriptor = MTL4ArgumentTableDescriptor()
        tableDescriptor.maxTextureBindCount = sources.count + 1
        let made = try Kernel(state: device.makeComputePipelineState(function: function), table: device.makeArgumentTable(descriptor: tableDescriptor))
        kernel.withLock { $0 = $0 ?? made }
    }

    /// The kernel reads `sources` at texture 0 on and writes the output after them, a pixel per thread.
    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        guard let kernel = kernel.withLock({ $0 }) else { return }
        // Not `for … in`: unoptimized, its iterator allocates.
        var index = 0
        while index < sources.count {
            let texture = if let binding = sources[index] { pass.bindings[binding].texture } else { pass.input.texture }
            kernel.table.setTexture(texture.gpuResourceID, index: index)
            index += 1
        }
        kernel.table.setTexture(pass.output.gpuResourceID, index: sources.count)
        encoder.setComputePipelineState(kernel.state)
        encoder.setArgumentTable(kernel.table)
        encoder.dispatchThreads(
            threadsPerGrid: MTLSize(width: pass.output.width, height: pass.output.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )
    }
}
