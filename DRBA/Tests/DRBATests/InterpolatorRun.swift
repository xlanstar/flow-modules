@testable import DRBA
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

/// Samples of the planes of a frame, as Metal reads them, as integers.
struct Planes {
    var size: PixelSize
    var pixelFormat: VideoPixelFormat
    /// Plane by plane, 8 bits as 16.
    var samples: [[UInt16]]

    struct Plane {
        let size: PixelSize
        let components: Int
    }

    static func planes(of pixelFormat: VideoPixelFormat, size: PixelSize) -> [Plane] {
        let (across, down, isTriPlanar) = switch pixelFormat {
        case .nv12, .p010: (2, 2, false)
        case .nv16, .p210: (2, 1, false)
        case .nv24, .p410: (1, 1, false)
        case .yuv420p, .yuv420p10: (2, 2, true)
        case .yuv422p, .yuv422p10: (2, 1, true)
        default: (1, 1, true)
        }
        let chroma = PixelSize(width: (size.width + across - 1) / across, height: (size.height + down - 1) / down)
        let luma = Plane(size: size, components: 1)
        return isTriPlanar
            ? [luma, Plane(size: chroma, components: 1), Plane(size: chroma, components: 1)]
            : [luma, Plane(size: chroma, components: 2)]
    }

    static func is8Bit(_ pixelFormat: VideoPixelFormat) -> Bool {
        [.nv12, .nv16, .nv24, .yuv420p, .yuv422p, .yuv444p].contains(pixelFormat)
    }
}

/// An interpolator with what Flow gives it: a queue, frames in textures, and the output's.
final class InterpolatorRun {
    static let library = Result {
        let device = try #require(MTLCreateSystemDefaultDevice())
        return try device.makeLibrary(URL: #require(Bundle.module.url(forResource: "DRBA", withExtension: "metallib")))
    }
    // Immutable; only the GPU reads its buffer.
    nonisolated(unsafe) static let weights = Result {
        try NetworkWeights(file: #require(Bundle.module.url(forResource: "v2_lite", withExtension: "weights")), device: library.get().device)
    }

    let size: PixelSize
    let pixelFormat: VideoPixelFormat
    let interpolator: FrameInterpolator
    private let device: any MTLDevice
    private let queue: any MTL4CommandQueue
    private let allocator: any MTL4CommandAllocator
    private let commandBuffer: any MTL4CommandBuffer
    private let residency: any MTLResidencySet
    private let output: [any MTLTexture]

    init(size: PixelSize, pixelFormat: VideoPixelFormat, color: ColorInfo = ColorInfo(matrix: 1), isHalved: Bool? = nil) throws {
        let library = try Self.library.get()
        device = library.device
        self.size = size
        self.pixelFormat = pixelFormat
        interpolator = try FrameInterpolator(
            size: size, pixelFormat: pixelFormat, color: color, weights: Self.weights.get(), library: library, isHalved: isHalved
        )
        queue = try #require(device.makeMTL4CommandQueue())
        allocator = try #require(device.makeCommandAllocator())
        commandBuffer = try #require(device.makeCommandBuffer())
        residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        output = try Self.textures(size, pixelFormat, device)
        residency.addAllocations(output)
        residency.commit()
    }

    private static func textures(_ size: PixelSize, _ pixelFormat: VideoPixelFormat, _ device: any MTLDevice) throws -> [any MTLTexture] {
        let is8Bit = Planes.is8Bit(pixelFormat)
        return try Planes.planes(of: pixelFormat, size: size).map { plane in
            let format: MTLPixelFormat = plane.components == 1 ? (is8Bit ? .r8Unorm : .r16Unorm) : (is8Bit ? .rg8Unorm : .rg16Unorm)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: plane.size.width, height: plane.size.height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            return try #require(device.makeTexture(descriptor: descriptor))
        }
    }

    /// A frame's textures, resident from then on.
    func upload(_ frame: Planes) throws -> [any MTLTexture] {
        let textures = try Self.textures(size, pixelFormat, device)
        for (texture, samples) in zip(textures, frame.samples) {
            let region = MTLRegionMake2D(0, 0, texture.width, texture.height)
            let row = samples.count / texture.height
            if Planes.is8Bit(pixelFormat) {
                texture.replace(region: region, mipmapLevel: 0, withBytes: samples.map { UInt8($0) }, bytesPerRow: row)
            } else {
                texture.replace(region: region, mipmapLevel: 0, withBytes: samples, bytesPerRow: row * 2)
            }
        }
        residency.addAllocations(textures)
        residency.commit()
        return textures
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, _ frames: [[any MTLTexture]], indices: [UInt64], position: Double) {
        interpolator.encode(encoder, position: position, index: { indices[$0 + 1] }, input: { frames[$0 + 1][$1] }, output: { output[$0] })
    }

    /// The GPU time in ms. `counting`: the allocations of `encode`. `frames`, `indices`: from the one before the current to the second after it.
    @discardableResult
    func run(_ frames: [[any MTLTexture]], indices: [UInt64], position: Double, counting allocations: AllocationCount? = nil) throws -> Double {
        allocator.reset()
        commandBuffer.beginCommandBuffer(allocator: allocator)
        commandBuffer.useResidencySet(residency)
        commandBuffer.useResidencySet(interpolator.residencySet)
        let encoder = try #require(commandBuffer.makeComputeCommandEncoder())
        allocations?.start()
        encode(encoder, frames, indices: indices, position: position)
        allocations?.stop()
        encoder.endEncoding()
        commandBuffer.endCommandBuffer()
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (time: Double, error: (any Error)?) = (0, nil)
        let options = MTL4CommitOptions()
        options.addFeedbackHandler { feedback in
            result = ((feedback.gpuEndTime - feedback.gpuStartTime) * 1000, feedback.error)
            done.signal()
        }
        queue.commit([commandBuffer], options: options)
        done.wait()
        if let error = result.error { throw error }
        return result.time
    }

    /// The output of the last `run`.
    func result() -> Planes {
        let is8Bit = Planes.is8Bit(pixelFormat)
        let samples = zip(output, Planes.planes(of: pixelFormat, size: size)).map { texture, plane in
            let (row, region) = (texture.width * plane.components, MTLRegionMake2D(0, 0, texture.width, texture.height))
            if is8Bit {
                var bytes = [UInt8](repeating: 0, count: row * texture.height)
                texture.getBytes(&bytes, bytesPerRow: row, from: region, mipmapLevel: 0)
                return bytes.map(UInt16.init)
            }
            var values = [UInt16](repeating: 0, count: row * texture.height)
            texture.getBytes(&values, bytesPerRow: row * 2, from: region, mipmapLevel: 0)
            return values
        }
        return Planes(size: size, pixelFormat: pixelFormat, samples: samples)
    }

    /// DRBA.h's `Selection` of the last `run`.
    struct Selection {
        let time: Float
        let slots: (Int32, Int32, Int32)
        let outer: Int32
        let isHeld: Int32
    }

    var selection: Selection { values(at: interpolator.layout.selection, count: 1, as: Selection.self)[0] }

    /// Values of the interpolator's buffer.
    func values<Value: BitwiseCopyable>(at address: UInt64, count: Int, as _: Value.Type) -> [Value] {
        let memory = interpolator.layout.memory
        let start = memory.contents() + Int(address - memory.gpuAddress)
        return Array(UnsafeRawBufferPointer(start: start, count: count * MemoryLayout<Value>.stride).bindMemory(to: Value.self))
    }
}
