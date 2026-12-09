import CoreGraphics
import FlowModuleSDK
import Metal
import Synchronization

/// An Anime4K shader's passes at one `//!HOOK` as one node: each pass a dispatch, what it saves for the next ones a
/// scratch texture, the last one the output. What it saves for the shader's passes at another hook (Clamp_Highlights'
/// STATSMAX) is its `savedTexture`, named after the module and the shader.
final class Anime4KShaderNode: Metal4ShaderNode {
    /// Where a dispatch reads a texture.
    private enum Source {
        case input
        case binding(Int)
        case scratch(Int)
    }

    /// A scratch texture's size, as a texture's size times a scale, and its format.
    private struct ScratchKey: Equatable {
        var texture: String
        var scale = 1.0
        var components = 4
    }

    private struct Step {
        let reads: [Source]
        /// The scratch texture it writes; `nil` for the output.
        let scratch: Int?
    }

    // @unchecked Sendable: the argument tables are used only on the Render thread.
    private struct Kernel: @unchecked Sendable {
        let states: [any MTLComputePipelineState]
        let tables: [any MTL4ArgumentTable]
    }

    let descriptor: NodeDescriptor
    private let shader: Anime4KShader
    private let hook: Anime4KHook
    private let passes: [Anime4KPass]
    private let steps: [Step]
    private let scratchCount: Int
    /// `NodeDescriptor.bindings` by the shader's names.
    private let bound: [String: String]
    private let library: ShaderLibrary
    private let kernel = Mutex<Kernel?>(nil)

    init(shader: Anime4KShader, hook: Anime4KHook, library: ShaderLibrary) {
        let passes = shader.passes.filter { $0.hook == hook }
        let name = shader.name.replacing("Anime4K_", with: "", maxReplacements: 1)
        let saved = Set(shader.passes.map(\.save))
        // NATIVE and OUTPUT are Flow's; only what the shader saves is its own.
        func global(_ texture: String) -> String {
            saved.contains(texture) ? "\(Anime4KModule.id).\(name).\(texture)" : texture
        }
        var bindings: [String] = []
        var bound: [String: String] = [:]
        func bind(_ texture: String) -> Int {
            bound[texture] = global(texture)
            if let index = bindings.firstIndex(of: global(texture)) { return index }
            bindings.append(global(texture))
            return bindings.count - 1
        }
        let lastRead = Dictionary(passes.enumerated().flatMap { index, pass in pass.reads.map { ($0, index) } }, uniquingKeysWith: max)
        // A scratch texture holds a pass's output until no later pass reads it, then the next one's of its size and format.
        var written: [String: Int] = [:]
        var slots: [ScratchKey] = []
        var keys: [String: ScratchKey] = [:]
        var steps: [Step] = []
        for (index, pass) in passes.enumerated() {
            let reads = pass.reads.map { texture -> Source in
                if let slot = written[texture] { return .scratch(slot) }
                return Self.isHooked(texture, at: hook) ? .input : .binding(bind(texture))
            }
            guard index < passes.count - 1 else {
                steps.append(Step(reads: reads, scratch: nil))
                break
            }
            let base = keys[pass.size.texture] ?? ScratchKey(texture: Self.isHooked(pass.size.texture, at: hook) ? "HOOKED" : pass.size.texture)
            let key = ScratchKey(texture: base.texture, scale: base.scale * pass.size.scale, components: pass.components)
            keys[pass.save] = key
            let busy = Set(written.filter { (lastRead[$0.key] ?? -1) >= index }.values)
            let slot = slots.indices.first { !busy.contains($0) && slots[$0] == key } ?? slots.count
            if slot == slots.count { slots.append(key) }
            written[pass.save] = slot
            steps.append(Step(reads: reads, scratch: slot))
        }
        // Bound only for their sizes, which `configure` reads in the context.
        for texture in [shader.condition?.texture].compactMap(\.self) + passes.map(\.size.texture)
        where written[texture] == nil && !Self.isHooked(texture, at: hook) && texture != "OUTPUT" {
            _ = bind(texture)
        }
        let last = passes[passes.count - 1]
        let spansHooks = Set(shader.passes.map(\.hook)).count > 1
        descriptor = NodeDescriptor(
            id: "\(Anime4KModule.id).\(name)" + (spansHooks ? ".\(hook == .main ? "main" : "pre-kernel")" : ""),
            hook: hook == .main ? .main : .preKernel,
            readsInput: steps.contains { $0.reads.contains { if case .input = $0 { true } else { false } } },
            bindings: bindings,
            savedTexture: Self.isHooked(last.save, at: hook) ? nil : global(last.save)
        )
        self.shader = shader
        self.hook = hook
        self.passes = passes
        self.steps = steps
        scratchCount = slots.count
        self.bound = bound
        self.library = library
    }

    /// Whether `texture` is the picture at `hook`, which the node reads as its input and replaces by saving it.
    private static func isHooked(_ texture: String, at hook: Anime4KHook) -> Bool {
        texture == "HOOKED" || hook == .main && texture == "MAIN"
    }

    /// `//!WHEN`, `//!WIDTH`, and `//!HEIGHT`, as mpv evaluates them.
    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        _ = try library.url()
        var sizes: [String: PixelSize] = [:]
        func size(of texture: String) throws -> PixelSize {
            if let size = sizes[texture] { return size }
            if Self.isHooked(texture, at: hook) { return input.size }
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
        var scratch = [ScratchTexture?](repeating: nil, count: scratchCount)
        var output = input.size
        for (pass, step) in zip(passes, steps) {
            let base = try size(of: pass.size.texture)
            output = PixelSize(
                width: Int((Double(base.width) * pass.size.scale).rounded()),
                height: Int((Double(base.height) * pass.size.scale).rounded())
            )
            sizes[pass.save] = output
            if let slot = step.scratch, scratch[slot] == nil {
                scratch[slot] = ScratchTexture(size: output, format: pass.components == 1 ? .r16Float : .rgba16Float)
            }
        }
        // As libplacebo: a saved texture sits where the source does, a replaced picture where it was.
        let offset = descriptor.savedTexture == nil ? input.offset : .zero
        return NodeTextures(output: NodeSpec(size: output, pixelFormat: .rgba16Float, offset: offset), scratch: scratch.compactMap(\.self))
    }

    func prepare(device: any MTLDevice) throws {
        if let made = kernel.withLock({ $0 }) {
            guard made.states[0].device.registryID == device.registryID else { throw ModuleError(.failed, "prepared for another GPU") }
            return
        }
        // Outside the lock: `encode` takes it on the Render thread.
        var states: [any MTLComputePipelineState] = []
        var tables: [any MTL4ArgumentTable] = []
        for (pass, step) in zip(passes, steps) {
            try states.append(device.makeComputePipelineState(function: library.function(pass.function, device: device)))
            let tableDescriptor = MTL4ArgumentTableDescriptor()
            tableDescriptor.maxTextureBindCount = step.reads.count + 1
            try tables.append(device.makeArgumentTable(descriptor: tableDescriptor))
        }
        let made = Kernel(states: states, tables: tables)
        kernel.withLock { $0 = $0 ?? made }
    }

    /// Each kernel reads its textures at index 0 on and writes after them, a pixel per thread.
    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        guard let kernel = kernel.withLock({ $0 }) else { return }
        // Not `for … in`: unoptimized, its iterator allocates.
        var index = 0
        while index < steps.count {
            let step = steps[index]
            let table = kernel.tables[index]
            var read = 0
            while read < step.reads.count {
                let texture = switch step.reads[read] {
                case .input: pass.input.texture
                case .binding(let binding): pass.bindings[binding].texture
                case .scratch(let slot): pass.scratch[slot]
                }
                table.setTexture(texture.gpuResourceID, index: read)
                read += 1
            }
            let output = if let slot = step.scratch { pass.scratch[slot] } else { pass.output }
            table.setTexture(output.gpuResourceID, index: step.reads.count)
            // What earlier dispatches wrote, or still read in a scratch texture this one reuses.
            if index > 0 { encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device) }
            encoder.setComputePipelineState(kernel.states[index])
            encoder.setArgumentTable(table)
            encoder.dispatchThreads(
                threadsPerGrid: MTLSize(width: output.width, height: output.height, depth: 1),
                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
            )
            index += 1
        }
    }
}
