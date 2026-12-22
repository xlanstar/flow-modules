import Anime4K
import FlowModuleSDK
import Foundation
import Metal

// GPU time per frame of every mode, each frame one command buffer as in Flow:
//   swift run Anime4KBenchmark [<source height> [<output height> [<frames>]]]
// Modes take turns, so that other load on the GPU meets them alike; compare the minimum when there is any.

struct Failure: Error {
    let message: String
}

/// A mode's nodes with their textures, for one source and output size.
struct Frame {
    /// The largest of a node's scratch textures, whose memory Flow gives to other passes too.
    private(set) var scratchBytes = 0
    private var passes: [(node: Anime4KNode, texture: (Anime4KTexture) -> any MTLTexture)] = []
    private let residency: any MTLResidencySet

    init(_ mode: Anime4KMode, source: any MTLTexture, output: PixelSize, library: any MTLLibrary) throws {
        let device = source.device
        residency = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        residency.addAllocation(source)
        var picture = (texture: source, spec: NodeSpec(size: PixelSize(width: source.width, height: source.height), pixelFormat: .rgba16Float))
        var saved: [String: (texture: any MTLTexture, spec: NodeSpec)] = [:]
        let nodes = mode.nodes.map { Anime4KNode(shader: $0, id: $0.id) { _ in library } }
        for hook in [Hook.main, .preKernel] {
            for node in nodes where node.descriptor.hook == hook {
                let binding = node.descriptor.bindings.first.flatMap { saved[$0] }
                let context = NodeContext(hook: hook, scaledSize: output, bindings: saved.mapValues(\.spec))
                guard let textures = try? node.configure(input: picture.spec, context: context) else { continue }
                try node.prepare(device: device)
                let input = picture.texture
                let written = try Self.texture(textures.output.size, textures.output.pixelFormat.metal, in: residency)
                let scratch = try textures.scratch.map { try Self.texture($0.size, $0.format.metal, in: residency) }
                scratchBytes = max(scratchBytes, scratch.reduce(0) { $0 + $1.allocatedSize })
                passes.append((node, { texture in
                    switch texture {
                    case .input: input
                    case .binding: binding?.texture ?? input
                    case .scratch(let index): scratch[index]
                    case .output: written
                    }
                }))
                if let name = node.descriptor.savedTexture { saved[name] = (written, textures.output) } else { picture = (written, textures.output) }
            }
        }
        residency.commit()
    }

    /// Milliseconds of the GPU.
    func run(on queue: any MTL4CommandQueue, allocator: any MTL4CommandAllocator) async throws -> Double {
        allocator.reset()
        guard let commands = queue.device.makeCommandBuffer() else { throw Failure(message: "no command buffer") }
        commands.beginCommandBuffer(allocator: allocator)
        commands.useResidencySet(residency)
        guard let encoder = commands.makeComputeCommandEncoder() else { throw Failure(message: "no encoder") }
        for pass in passes {
            encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device)
            pass.node.encode(encoder, texture: pass.texture)
        }
        encoder.endEncoding()
        commands.endCommandBuffer()
        return try await withCheckedThrowingContinuation { continuation in
            let options = MTL4CommitOptions()
            options.addFeedbackHandler { feedback in
                if let error = feedback.error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (feedback.gpuEndTime - feedback.gpuStartTime) * 1000)
                }
            }
            queue.commit([commands], options: options)
        }
    }

    private static func texture(_ size: PixelSize, _ format: MTLPixelFormat, in residency: any MTLResidencySet) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.width, height: size.height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = residency.device.makeTexture(descriptor: descriptor) else { throw Failure(message: "no texture") }
        residency.addAllocation(texture)
        return texture
    }
}

/// Noise, as the kernels' time does not depend on the picture but a constant one might compress better.
func makeSource(_ size: PixelSize, on device: any MTLDevice) throws -> any MTLTexture {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: size.width, height: size.height, mipmapped: false)
    guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure(message: "no texture") }
    let pixels = (0..<size.width * size.height * 4).map { _ in Float16.random(in: 0...1) }
    texture.replace(region: MTLRegionMake2D(0, 0, size.width, size.height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: size.width * 8)
    return texture
}

let numbers = CommandLine.arguments.dropFirst().compactMap { Int($0) }
let heights = (source: numbers.first ?? 1080, output: numbers.dropFirst().first ?? 2160)
let frames = numbers.dropFirst(2).first ?? 60
let warmUp = 10
guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.metal4),
      let queue = device.makeMTL4CommandQueue(), let allocator = device.makeCommandAllocator()
else { throw Failure(message: "no Metal 4 GPU") }
// SwiftPM's resource bundle, next to the executable.
guard let resources = Bundle.main.url(forResource: "Anime4K_Anime4K", withExtension: "bundle").flatMap(Bundle.init(url:)),
      let url = resources.url(forResource: "Anime4K", withExtension: "metallib")
else { throw Failure(message: "no Anime4K.metallib") }
let library = try device.makeLibrary(URL: url)
func size(_ height: Int) -> PixelSize { PixelSize(width: height * 16 / 9, height: height) }
let source = try makeSource(size(heights.source), on: device)
let modes = try Anime4KMode.official.map { ($0, try Frame($0, source: source, output: size(heights.output), library: library)) }
var times = modes.map { _ in [Double]() }
for frame in 0..<warmUp + frames {
    for (index, mode) in modes.enumerated() {
        let time = try await mode.1.run(on: queue, allocator: allocator)
        if frame >= warmUp { times[index].append(time) }
    }
}
print("\(device.name), \(heights.source)p to \(heights.output)p, \(frames) frames\nmode            min ms  median ms  scratch MB")
for ((mode, frame), times) in zip(modes, times) {
    let sorted = times.sorted()
    let name = "\(mode.name) (\(mode.quality))".padding(toLength: 13, withPad: " ", startingAt: 0)
    print(name + String(format: "%9.2f%11.2f%12.0f", sorted[0], sorted[sorted.count / 2], Double(frame.scratchBytes) / 1e6))
}
