import FlowModuleABI
// For `Metal4NodePass.init`, which only Flow calls.
@testable import FlowModuleSDK
import MallocCounter
import Metal

/// Encodes into a Metal 4 compute encoder as Flow's Render thread does, with a pass of small textures, counting heap
/// allocations.
struct EncodeHarness {
    struct Failure: Error {}

    /// Bindings the pass carries: at least as many as any node binds.
    static let bindingCount = 16

    let device: any MTLDevice
    private let allocator: any MTL4CommandAllocator
    private let texture: any MTLTexture
    private let uniforms: any MTLBuffer

    init() throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 8, height: 8, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        guard let device = MTLCreateSystemDefaultDevice(),
              let allocator = device.makeCommandAllocator(),
              let texture = device.makeTexture(descriptor: descriptor),
              let uniforms = device.makeBuffer(length: 256, options: .storageModeShared)
        else { throw Failure() }
        self.device = device
        self.allocator = allocator
        self.texture = texture
        self.uniforms = uniforms
    }

    /// Heap allocations on this thread while `encode` runs the second time, after a first that lets Metal set up;
    /// `nil` if another malloc logger is installed.
    func allocations(_ encode: (any MTL4ComputeCommandEncoder, Metal4NodePass) -> Void) throws -> UInt64? {
        // Never committed, so the allocator's memory is free again.
        allocator.reset()
        guard let commandBuffer = device.makeCommandBuffer() else { throw Failure() }
        commandBuffer.beginCommandBuffer(allocator: allocator)
        defer { commandBuffer.endCommandBuffer() }
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { throw Failure() }
        defer { encoder.endEncoding() }
        var binding = FlowMetal4NodeTexture.empty()
        binding.texture = .passUnretained(texture)
        binding.multiplier = 1
        return withUnsafePointer(to: binding) { binding in
            let pointers = [UnsafePointer<FlowMetal4NodeTexture>?](repeating: binding, count: Self.bindingCount)
            return pointers.withUnsafeBufferPointer { pointers in
                var flow = FlowMetal4NodePass.empty()
                flow.input = .passUnretained(texture)
                flow.input_multiplier = 1
                flow.bindings = pointers.baseAddress
                flow.binding_count = UInt32(pointers.count)
                flow.output = .passUnretained(texture)
                flow.uniforms = uniforms.contents()
                flow.uniform_address = uniforms.gpuAddress
                flow.uniform_length = UInt32(uniforms.length)
                flow.headroom = 1
                let pass = Metal4NodePass(flow)
                encode(encoder, pass)
                guard malloc_counter_start() == 0 else { return nil }
                encode(encoder, pass)
                return malloc_counter_stop()
            }
        }
    }
}
