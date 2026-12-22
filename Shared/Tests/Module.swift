import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

extension Trait where Self == ConditionTrait {
    static var requiresMetal4: Self { .enabled(if: TestDisplayNode.supportsMetal4, "no Metal 4 GPU") }

    /// For `encodeAllocations`.
    static var requiresNoDebugLayer: Self {
        .disabled(if: ProcessInfo.processInfo.environment["MTL_DEBUG_LAYER"] == "1", "Metal's debug layer allocates")
    }

    /// For what only prints times.
    static var isBenchmark: Self {
        .enabled(if: ProcessInfo.processInfo.environment["BENCHMARK"] == "1", "run scripts/check.sh --benchmark")
    }
}

extension TestDisplayNode {
    /// `configure` for a picture of `size`, also NATIVE's unless given.
    func configure(_ size: PixelSize, nativeSize: PixelSize? = nil, scaledSize: PixelSize) throws(ModuleError) -> NodeTextures {
        let input = NodeSpec(size: size, pixelFormat: descriptor.hook == .plane(.luma) ? .r16Float : .rgba16Float)
        return try configure(input: input, context: NodeContext(hook: descriptor.hook, nativeSize: nativeSize ?? size, scaledSize: scaledSize))
    }

    func runs(_ size: PixelSize, nativeSize: PixelSize? = nil, scaledSize: PixelSize) -> Bool {
        (try? configure(size, nativeSize: nativeSize, scaledSize: scaledSize)) != nil
    }
}

extension NodeTextures {
    /// Of the scratch textures, for benchmarks.
    var scratchMegabytes: Double {
        scratch.reduce(0) { sum, texture in
            let bytes = switch texture.format {
            case .r16Float: 2
            case .rg16Float, .r32Float: 4
            case .rgba16Float, .rg32Float: 8
            case .rgba32Float: 16
            }
            return sum + Double(texture.size.width * texture.size.height * bytes) / 1e6
        }
    }
}

/// Flow deactivates `Module` and frees it once nothing uses it, though it made and prepared an entry of the node type
/// `type`. `resources` has its metallib.
@MainActor
func expectReleasesEverything<Module: FlowModule>(_: Module.Type, type: String, resources: URL?) async throws {
    let host = try TestHost(Module.self, resources: resources)
    try host.activate()
    let device = try #require(MTLCreateSystemDefaultDevice())
    for node in try #require(host.nodeType(type)).make() {
        try node.prepare(device: device)
    }
    host.retire()
    while !host.isDestroyed {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(host.liveReferences == 0)
}

/// What a kernel should bind: textures from index 0 on, some of them scratch textures by index.
struct ExpectedKernel {
    let function: String
    /// `nil` for a texture that is not scratch.
    let scratch: [Int?]
}

/// Each of a pass's `kernels`, in order, has the textures it binds and reads only scratch textures written before; and
/// some kernel needs all `scratchCount`, so fewer would not do.
func expectKernelsFit(_ kernels: [ExpectedKernel], scratchCount: Int, library: any MTLLibrary, _ name: String) throws {
    var steps: [(reads: Set<Int>, writes: Set<Int>)] = []
    for kernel in kernels {
        var reflection: MTLComputePipelineReflection?
        _ = try library.device.makeComputePipelineState(
            function: #require(library.makeFunction(name: kernel.function)), options: .bindingInfo, reflection: &reflection
        )
        let bindings = try #require(reflection).bindings.filter { $0.type == .texture }.sorted { $0.index < $1.index }
        #expect(bindings.map(\.index) == Array(kernel.scratch.indices), "\(kernel.function)")
        var step = (reads: Set<Int>(), writes: Set<Int>())
        for (binding, scratch) in zip(bindings, kernel.scratch) {
            guard let scratch else { continue }
            if binding.access != .writeOnly { step.reads.insert(scratch) }
            if binding.access != .readOnly { step.writes.insert(scratch) }
        }
        let written = steps.reduce(into: Set<Int>()) { $0.formUnion($1.writes) }
        #expect(written.isSuperset(of: step.reads), "\(kernel.function)")
        steps.append(step)
    }
    var needed: Set<Int> = []
    var peak = 0
    for step in steps.reversed() {
        peak = max(peak, needed.union(step.reads).union(step.writes).count)
        needed = needed.subtracting(step.writes).union(step.reads)
    }
    #expect(peak == scratchCount, "\(name)")
}
