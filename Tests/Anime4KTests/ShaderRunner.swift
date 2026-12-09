import Anime4K
import CoreGraphics
import Foundation
import Metal

/// Runs shaders as mpv does, with plain Metal compute: every `.main` pass in order, then every `.preKernel` pass, then
/// the picture scaled bilinearly to the output (mpv's `--scale=bilinear`).
final class ShaderRunner {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let library: any MTLLibrary
    private var pipelines: [String: any MTLComputePipelineState] = [:]
    /// Seconds the GPU took for the last `render`.
    private(set) var gpuTime = 0.0

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw Failure(description: "no Metal device")
        }
        self.device = device
        self.queue = queue
        library = try device.makeLibrary(URL: TestResources.directory().appending(path: "Anime4K.metallib"))
    }

    func pipeline(_ function: String) throws -> any MTLComputePipelineState {
        if let pipeline = pipelines[function] { return pipeline }
        guard let kernel = library.makeFunction(name: function) else { throw Failure(description: "no function \(function)") }
        let pipeline = try device.makeComputePipelineState(function: kernel)
        pipelines[function] = pipeline
        return pipeline
    }

    /// `source` as RGBA, row-major, through `shaders` to `width`×`height`, as RGBA floats.
    func render(_ shaders: [Anime4KShader], source: Picture, width: Int, height: Int) throws -> Picture {
        let main = try texture(source)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            throw Failure(description: "no command buffer")
        }
        var textures = ["MAIN": main, "NATIVE": main]
        let output = CGSize(width: width, height: height)
        for hook in [Anime4KHook.main, .preKernel] {
            for shader in shaders {
                let passes = shader.passes.filter { $0.hook == hook }
                guard !passes.isEmpty else { continue }
                // MAIN changes only at a shader's last pass, so its first pass decides for all, as mpv's per pass.
                if let condition = shader.condition,
                   !condition.holds(output: output, texture: try size(of: condition.texture, in: textures, output: output)) {
                    continue
                }
                for pass in passes {
                    let size = try size(of: pass.size.texture, in: textures, output: output)
                    let target = try texture(
                        width: Int((size.width * pass.size.scale).rounded()), height: Int((size.height * pass.size.scale).rounded()),
                        format: pass.components == 1 ? .r16Float : .rgba16Float
                    )
                    try dispatch(pass.function, reads: pass.reads.map { try lookup($0, in: textures) }, output: target, encoder: encoder)
                    textures[pass.save == "HOOKED" ? "MAIN" : pass.save] = target
                }
            }
        }
        let result = try texture(width: width, height: height, format: .rgba32Float)
        try dispatch("anime4k_resample", reads: [lookup("MAIN", in: textures)], output: result, encoder: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        gpuTime = commands.gpuEndTime - commands.gpuStartTime
        return picture(of: result)
    }

    /// `texture` scaled bilinearly to `width`×`height`, as mpv's `--scale=bilinear`.
    func scale(_ texture: any MTLTexture, width: Int, height: Int) throws -> Picture {
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            throw Failure(description: "no command buffer")
        }
        let result = try self.texture(width: width, height: height, format: .rgba32Float)
        try dispatch("anime4k_resample", reads: [texture], output: result, encoder: encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }
        return picture(of: result)
    }

    /// `picture` in a shared `rgba16Float` texture, as the picture a node reads.
    func texture(_ picture: Picture) throws -> any MTLTexture {
        let texture = try texture(width: picture.width, height: picture.height, format: .rgba16Float)
        texture.replace(
            region: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0,
            withBytes: picture.pixels.map(Float16.init), bytesPerRow: picture.width * 8
        )
        return texture
    }

    private func picture(of result: any MTLTexture) -> Picture {
        let (width, height) = (result.width, result.height)
        var pixels = [Float](repeating: 0, count: width * height * 4)
        result.getBytes(&pixels, bytesPerRow: width * 16, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return Picture(width: width, height: height, pixels: pixels)
    }

    private func dispatch(_ function: String, reads: [any MTLTexture], output: any MTLTexture, encoder: any MTLComputeCommandEncoder) throws {
        encoder.setComputePipelineState(try pipeline(function))
        for (index, texture) in reads.enumerated() {
            encoder.setTexture(texture, index: index)
        }
        encoder.setTexture(output, index: reads.count)
        encoder.dispatchThreads(
            MTLSize(width: output.width, height: output.height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1)
        )
    }

    private func lookup(_ name: String, in textures: [String: any MTLTexture]) throws -> any MTLTexture {
        guard let texture = textures[name == "HOOKED" ? "MAIN" : name] else { throw Failure(description: "no texture \(name)") }
        return texture
    }

    private func size(of name: String, in textures: [String: any MTLTexture], output: CGSize) throws -> CGSize {
        if name == "OUTPUT" { return output }
        let texture = try lookup(name, in: textures)
        return CGSize(width: texture.width, height: texture.height)
    }

    func texture(width: Int, height: Int, format: MTLPixelFormat) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure(description: "no texture") }
        return texture
    }
}

/// RGBA floats, row-major.
struct Picture {
    let width: Int
    let height: Int
    let pixels: [Float]

    /// Raw RGB24 or little-endian RGB48, as scripts/make-goldens.py writes; alpha 1.
    init<Channel: FixedWidthInteger & UnsignedInteger>(raw url: URL, _ channel: Channel.Type, width: Int, height: Int) throws {
        let data = try Data(contentsOf: url)
        let count = width * height * 3
        guard data.count == count * MemoryLayout<Channel>.size else {
            throw ShaderRunner.Failure(description: "\(url.lastPathComponent): wrong size")
        }
        var pixels = [Float](repeating: 1, count: width * height * 4)
        data.withUnsafeBytes { bytes in
            for index in 0..<count {
                let value = Channel(littleEndian: bytes.loadUnaligned(fromByteOffset: index * MemoryLayout<Channel>.size, as: Channel.self))
                pixels[index / 3 * 4 + index % 3] = Float(value) / Float(Channel.max)
            }
        }
        self.init(width: width, height: height, pixels: pixels)
    }

    init(width: Int, height: Int, pixels: [Float]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Of R, G, B against `reference`, this clamped to [0, 1] as mpv's screenshot.
    func psnr(against reference: Picture) -> Double {
        var sum = 0.0
        for index in pixels.indices where index % 4 != 3 {
            let difference = Double(min(max(pixels[index], 0), 1) - reference.pixels[index])
            sum += difference * difference
        }
        let mse = sum / Double(width * height * 3)
        return mse == 0 ? .infinity : 10 * log10(1 / mse)
    }
}
