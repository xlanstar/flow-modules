import FlowModuleSDK
import Metal

/// The pass of a node as kernels run in order, each reading what earlier ones wrote. With a margin, they run on one
/// horizontal band of the picture after another, so that scratch textures are only a band high.
struct DispatchList: Sendable {
    private let dispatches: [Dispatch]
    private let kernels: [Metal4ComputeKernel]
    private let margin: Int?
    private let bandCount: Int?

    /// `margin`: the rows beyond its own a band needs in the scratch textures, for what kernels read of the ones before.
    /// `bandCount`: other than what pays, for tests.
    init(_ dispatches: [Dispatch], margin: Int? = nil, bandCount: Int? = nil) {
        self.dispatches = dispatches
        self.margin = margin
        self.bandCount = bandCount
        kernels = dispatches.map { Metal4ComputeKernel(function: $0.function, textures: $0.textures.count, buffers: 1) }
    }

    /// For `configure`: textures of `formats`, as wide as the input.
    func scratch(_ formats: [TextureFormat], for input: PixelSize) -> [ScratchTexture] {
        let height = margin.map { Band.height(for: input, margin: $0, count: bandCount) } ?? input.height
        var textures = formats.map { ScratchTexture(size: PixelSize(width: input.width, height: height), format: $0) }
        if dispatches.contains(where: { $0.grid == .pairs }) {
            textures.append(ScratchTexture(size: PixelSize(width: input.width, height: (height + 1) / 2), format: .r16Float))
        }
        return textures
    }

    func prepare(device: any MTLDevice, host: ModuleHost) throws {
        for kernel in kernels {
            // Again for each kernel not made yet: Metal takes 0.1 ms, and nothing keeps the library.
            try kernel.prepare(device: device, library: host.makeShaderLibrary(device: device))
        }
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        let height = pass.input.texture.height
        let scratchHeight = pass.scratch.count > 0 ? min(pass.scratch[0].height, height) : height
        var row = 0
        var offset = 0
        while row < height {
            let band = Band(from: row, height: scratchHeight, margin: margin ?? 0, pictureHeight: height, multiplier: pass.input.multiplier)
            // A decoded plane may have another size than planned: its bands may not fit in the uniforms, or not move on.
            guard band.nextRow > row, offset + MemoryLayout<Band>.stride <= pass.uniformLength else { break }
            pass.storeUniform(band, at: offset)
            encode(encoder, pass: pass, uniforms: pass.uniformAddress + UInt64(offset), isFirst: row == 0)
            row = band.nextRow
            offset += MemoryLayout<Band>.stride
        }
    }

    private func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass, uniforms: UInt64, isFirst: Bool) {
        // Not `for … in`, whose iterator allocates in debug builds.
        var index = 0
        while index < kernels.count {
            defer { index += 1 }
            // Each dispatch reads what the one before it wrote, or writes what that read.
            if index > 0 || !isFirst { encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device) }
            let textures = dispatches[index].textures
            kernels[index].dispatch(encoder, size: pass.texture(dispatches[index].grid)) { table in
                table.setAddress(uniforms, index: 0)
                var index = 0
                while index < textures.count {
                    table.setTexture(pass.texture(textures[index]).gpuResourceID, index: index)
                    index += 1
                }
            }
        }
    }
}

/// One kernel, with its textures from index 0 on, and at buffer 0 the `Band`.
struct Dispatch: Sendable {
    let function: String
    let textures: [PassTexture]
    /// A thread runs for each of its pixels.
    var grid = PassTexture.input
}

/// A texture of a `Metal4NodePass`.
enum PassTexture: Sendable, Equatable {
    case input
    /// The first of `bindings`.
    case binding
    case scratch(Int)
    case output
    /// Only a grid, with a row for each two of the scratch textures: `Metal4ComputeKernel` dispatches a texture's size.
    case pairs
}

extension Metal4NodePass {
    fileprivate func texture(_ texture: PassTexture) -> any MTLTexture {
        switch texture {
        case .input: input.texture
        case .binding: bindings[0].texture
        case .scratch(let index): scratch[index]
        case .output: output
        case .pairs: scratch[scratch.count - 1]
        }
    }
}

/// A horizontal band of the picture, in rows of the scratch textures: `shared::Band` of Kernels.h, which says more.
struct Band {
    let origin: UInt16
    let first: UInt16
    let end: UInt16
    let height: UInt16
    let multiplier: Float

    /// The band from the picture's `row` on. The first and the last band's scratch textures end where the picture does,
    /// so that a sampler clamps at its edges as in one band.
    init(from row: Int, height: Int, margin: Int, pictureHeight: Int, multiplier: Float) {
        let margin = Self.even(margin)
        let origin = min(max(row - margin, 0), pictureHeight - height)
        self.origin = UInt16(origin)
        first = UInt16(row - origin)
        end = UInt16(origin + height == pictureHeight ? height : max(height - margin, 0) / 2 * 2)
        self.height = UInt16(height)
        self.multiplier = multiplier
    }

    /// The picture's first row of the next one.
    var nextRow: Int { Int(origin) + Int(end) }

    /// Of the scratch textures for `count` bands, or as many as pay.
    static func height(for picture: PixelSize, margin: Int, count: Int? = nil) -> Int {
        let margin = Self.even(margin)
        let inner = picture.height - 2 * margin
        let rows = max(pixels / picture.width, rowsPerMargin * margin)
        let count = min(count ?? (inner + rows / 2) / rows, most)
        guard count > 1, inner > 0 else { return picture.height }
        // A kernel's thread may compute two rows, which must be the same two in any band: each starts at an even one.
        return min(Self.even((inner + count - 1) / count) + 2 * margin + picture.height % 2, picture.height)
    }

    private static func even(_ value: Int) -> Int { (value + 1) / 2 * 2 }
    /// At each barrier the GPU waits for the last threads, so bands need enough of them: with these four at 1080p, a
    /// network takes up to 5% longer than in one on an M4 Max, in eight up to 18%.
    private static let pixels = 1 << 19
    /// Kernels compute as many rows again for each band as its margin has, on average: about a 32nd.
    private static let rowsPerMargin = 32
    /// A cap whose uniforms fit in `Metal4NodePass.uniformLength`.
    private static let most = 16
}
