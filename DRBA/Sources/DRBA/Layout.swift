import FlowModuleSDK
import Metal

/// Where the kernels' data is: one buffer, and the last block's flow and mask in textures.
struct Layout {
    let memory: any MTLBuffer
    let flow: any MTLTexture
    let mask: any MTLTexture
    let levels: [Level]
    let isTriPlanar: Bool

    /// The encoder's two buffers, at half of level 2.
    let encoder: [UInt64]
    let encoderSize: PixelSize
    let encoderSizeConstant: UInt64
    /// One of the residual convolutions at a time.
    let coefficients: UInt64
    let thumbnails: [UInt64]
    let similarities: UInt64
    /// DRBA.h's `Change` of each slot.
    let changes: [UInt64]
    let source: UInt64
    let thumbnailStep: UInt64
    /// Of luma and of chroma.
    let planeGeometry: [UInt64]
    let request: UInt64
    let selection: UInt64
    /// `NetworkSize.regionSizes`, the whole picture last, and the levels of each.
    let regionSizes: [SIMD2<Int32>]
    let regionLevels: [[RegionLevel]]
    /// What the blocks compute between a level and its output, in `memory`. Its borders are where they are for one region
    /// size, and have to be zero again for another.
    let blockPixels: Range<Int>

    /// DRBA.h's `Request`.
    private struct Request {
        var time: Float
        var slots: (Int32, Int32, Int32)
        var region: Region
    }

    /// DRBA.h's `Change`.
    struct Change {
        var isCut: Int32 = 0
        var first = SIMD2<Int32>(repeating: .max)
        var last = SIMD2<Int32>.zero

        /// The interval's outputs are its nearest frames.
        var isHeld: Bool { isCut != 0 || first.x >= last.x }
    }

    /// The part of a level in a region.
    struct RegionLevel {
        let size: PixelSize
        /// DRBA.h's `Extent`.
        let extent: UInt64
        let sizeConstant: UInt64
        let halfSizeConstant: UInt64
        let quarterSizeConstant: UInt64

        var halfSize: PixelSize { PixelSize(width: size.width / 2, height: size.height / 2) }
        var quarterSize: PixelSize { PixelSize(width: size.width / 4, height: size.height / 4) }
    }

    struct Level {
        let size: PixelSize
        /// Pixels of the picture for each of the level's, as a constant.
        let scale: UInt64
        /// The same of level 2, for the features.
        let featureScale: UInt64
        let sizeConstant: UInt64
        /// The frame of each slot, one after another.
        let frames: [UInt64]
        let gathered: UInt64
        /// Of the block's first convolution, the part from the frames' features.
        let featureSums: UInt64
        /// The block's channels at a half and a quarter of the level.
        let half: UInt64
        let quarter: UInt64
        let output: UInt64
    }

    init(size: NetworkSize, source: SourceLayout, device: any MTLDevice) throws {
        var arena = Arena()
        let slots = 0..<Network.frameCount
        let largest = size.levels[2]
        let frames = size.levels.map { size in
            let first = arena.pixels(size, channels: Network.frameChannels, count: Network.frameCount)
            return slots.map { first + $0 * (size.width + 2) * (size.height + 2) * Network.frameChannels * 2 }
        }
        let blockStart = arena.length
        let levelOffsets = size.levels.indices.map { level in
            let (size, block) = (size.levels[level], Network.blocks[level])
            return (
                gathered: arena.pixels(size, channels: block.gathered),
                half: arena.pixels(PixelSize(width: size.width / 2, height: size.height / 2), channels: block.channels / 2),
                quarter: arena.pixels(PixelSize(width: size.width / 4, height: size.height / 4), channels: block.channels)
            )
        }
        blockPixels = blockStart..<arena.length
        let featureSums = size.levels.indices.map { arena.reserve(size.levels[$0].width * size.levels[$0].height / 4 * Network.blocks[$0].channels) }
        let outputs = size.levels.indices.map { arena.reserve(size.levels[$0].width * size.levels[$0].height * Network.blocks[$0].outputSlices * 8) }
        let encoderSize = PixelSize(width: largest.width / 2, height: largest.height / 2)
        let encoder = (0..<2).map { _ in arena.pixels(encoderSize, channels: Network.featureChannels) }
        let coefficients = arena.reserve(zip(size.levels, Network.blocks).map { level, block in
            Self.tileCount(PixelSize(width: level.width / 4, height: level.height / 4)) * 16 * block.channels * 2
        }.max() ?? 0)
        let thumbnails = slots.map { _ in arena.reserve(Network.thumbnailSize * Network.thumbnailSize * 6) }
        let similarities = arena.reserve(Network.frameCount * Network.thumbnailSize * 4)
        let firstChange = arena.reserve(Network.frameCount * MemoryLayout<Change>.stride)
        changeOffsets = slots.map { firstChange + $0 * MemoryLayout<Change>.stride }
        let request = arena.reserve(MemoryLayout<Request>.stride)
        let selection = arena.reserve(64)
        let constants = arena.reserve(16384)

        guard let memory = device.makeBuffer(length: arena.length, options: .storageModeShared) else { throw ModuleError(.failed, "no memory for the network") }
        memory.label = "DRBA"
        // The borders of the pixels stay zero.
        memset(memory.contents(), 0, memory.length)
        var next = constants
        func constant<Value: BitwiseCopyable>(_ value: Value) -> UInt64 {
            memory.contents().storeBytes(of: value, toByteOffset: next, as: Value.self)
            defer { next += (MemoryLayout<Value>.size + 15) / 16 * 16 }
            return memory.gpuAddress + UInt64(next)
        }
        func constant(_ size: PixelSize) -> UInt64 { constant(SIMD2(Int32(size.width), Int32(size.height))) }
        func address(_ offset: Int) -> UInt64 { memory.gpuAddress + UInt64(offset) }

        levels = levelOffsets.enumerated().map { level, offsets in
            let (pixels, scale) = (size.levels[level], size.scales[level])
            return Level(
                size: pixels,
                scale: constant(Int32(scale)),
                featureScale: constant(Int32(scale / size.scales[2])),
                sizeConstant: constant(pixels),
                frames: frames[level].map(address),
                gathered: address(offsets.gathered),
                featureSums: address(featureSums[level]),
                half: address(offsets.half),
                quarter: address(offsets.quarter),
                output: address(outputs[level])
            )
        }
        regionSizes = size.regionSizes
        regionLevels = regionSizes.map { cells in
            size.levels.enumerated().map { level, whole in
                let cell = Network.cellSize >> (2 - level)
                let part = PixelSize(width: Int(cells.x) * cell, height: Int(cells.y) * cell)
                return RegionLevel(
                    size: part,
                    extent: constant((
                        SIMD2(Int32(part.width), Int32(part.height)), SIMD2(Int32(whole.width), Int32(whole.height)), Int32(cell)
                    )),
                    sizeConstant: constant(part),
                    halfSizeConstant: constant(PixelSize(width: part.width / 2, height: part.height / 2)),
                    quarterSizeConstant: constant(PixelSize(width: part.width / 4, height: part.height / 4))
                )
            }
        }
        self.encoder = encoder.map(address)
        self.encoderSize = encoderSize
        encoderSizeConstant = constant(encoderSize)
        self.coefficients = address(coefficients)
        self.thumbnails = thumbnails.map(address)
        self.similarities = address(similarities)
        changes = changeOffsets.map(address)
        self.request = address(request)
        self.selection = address(selection)
        self.memory = memory
        requestOffset = request

        isTriPlanar = source.isTriPlanar
        // Frame.metal's `Source`.
        self.source = constant((source.matrix[0], source.matrix[1], source.matrix[2], source.chromaScale, source.chromaOffset, Int32(source.isTriPlanar ? 1 : 0)))
        thumbnailStep = constant(SIMD2(Float(size.padded.width), Float(size.padded.height)) / Float(Network.thumbnailSize))
        // Output.metal's `PlaneGeometry`.
        planeGeometry = [
            constant((SIMD2<Float>(1, 1), SIMD2<Float>.zero, Float(size.scales[2]))),
            constant((source.chromaScale, source.chromaOffset, Float(size.scales[2]))),
        ]

        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: largest.width, height: largest.height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor) else { throw ModuleError(.failed, "no memory for the flow") }
            return texture
        }
        flow = try texture(.rgba16Float)
        mask = try texture(.r16Float)
    }

    private let requestOffset: Int
    private let changeOffsets: [Int]

    func setRequest(time: Float, slots: SIMD3<Int32>, region: Region) {
        let request = Request(time: time, slots: (slots.x, slots.y, slots.z), region: region)
        memory.contents().storeBytes(of: request, toByteOffset: requestOffset, as: Request.self)
    }

    /// As `findCut` and `findChange` left it.
    func change(slot: Int) -> Change { memory.contents().load(fromByteOffset: changeOffsets[slot], as: Change.self) }

    /// Before the GPU finds the change of another frame.
    func resetChange(slot: Int) { memory.contents().storeBytes(of: Change(), toByteOffset: changeOffsets[slot], as: Change.self) }

    /// Of the residual convolutions, which take them by 16.
    static func tileCount(_ size: PixelSize) -> Int {
        ((size.width + 1) / 2 * ((size.height + 1) / 2) + 15) / 16 * 16
    }
}

/// Offsets in a buffer to make.
private struct Arena {
    private(set) var length = 0

    mutating func reserve(_ bytes: Int) -> Int {
        defer { length += (bytes + 255) / 256 * 256 }
        return length
    }

    /// Half precision, with a border. After it, what convolutions read past its end in steps of 16 pixels and drop: a row
    /// of zeros for an odd height, and 32 pixels.
    mutating func pixels(_ size: PixelSize, channels: Int, count: Int = 1) -> Int {
        reserve((count * (size.width + 2) * (size.height + 2) + (size.width + 2) + 32) * channels * 2)
    }
}
