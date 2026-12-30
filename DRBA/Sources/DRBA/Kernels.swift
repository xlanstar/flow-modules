import FlowModuleSDK
import Metal

/// Makes the steps, and each pipeline state once.
struct Kernels {
    let library: any MTLLibrary
    private var pipelines: [String: any MTLComputePipelineState] = [:]

    init(library: any MTLLibrary) {
        self.library = library
    }

    // MARK: Source frames

    mutating func frame(slot: Int, _ layout: Layout, _ weights: NetworkWeights) throws -> [Step] {
        let (slices, features) = (Network.featureChannels / 4, layout.levels[2].frames[slot])
        let (size, constant) = (layout.encoderSize, layout.encoderSizeConstant)
        var steps: [Step] = []
        for level in layout.levels {
            steps.append(try pixels("shrinkPicture", [0, level.frames[slot], 0, level.sizeConstant, layout.source, level.scale], level.size, isBarrier: false))
        }
        let thumbnail = PixelSize(width: Network.thumbnailSize, height: Network.thumbnailSize)
        steps.append(try pixels("shrinkToThumbnail", [0, layout.thumbnails[slot], 0, layout.thumbnailStep, layout.source], thumbnail))
        steps.append(try pixels("encodePicture", [features, layout.encoder[0], weights.address(.encoder(0)), constant], size, slices: slices))
        for index in 1...2 {
            steps.append(try blocks(
                "convolve_16_16", [layout.encoder[index - 1], layout.encoder[index % 2], weights.address(.encoder(index)), constant], size, count: 1
            ))
        }
        steps.append(try blocks("upsampleFeatures", [layout.encoder[0], features, weights.address(.encoder(3)), constant], size, count: 4))
        for level in layout.levels.dropLast() {
            steps.append(try pixels("shrinkFeatures", [features, level.frames[slot], 0, level.sizeConstant, 0, level.featureScale], level.size, slices: slices, isBarrier: false))
        }
        steps[steps.count - 1].isBarrier = true
        return steps
    }

    /// The frame in `slot` against the one before it.
    mutating func comparison(slot: Int, before: Int, _ layout: Layout) throws -> [Step] {
        let size = Network.thumbnailSize
        let similarity = layout.similarities + UInt64(slot * size * 4)
        let level = layout.levels[2]
        return [
            try pixels(
                "findChange", [level.frames[slot], layout.changes[slot], level.frames[before], level.sizeConstant],
                PixelSize(width: level.size.width / 4, height: level.size.height / 4), isBarrier: false
            ),
            try step(
                "compareThumbnails", [layout.thumbnails[slot], similarity, layout.thumbnails[before]],
                threads: MTLSize(width: size, height: size, depth: 1), threadgroup: MTLSize(width: size, height: 1, depth: 1)
            ),
            try step("findCut", [similarity, layout.changes[slot]], threads: Self.one, threadgroup: Self.one),
        ]
    }

    private static let one = MTLSize(width: 1, height: 1, depth: 1)

    // MARK: Outputs

    mutating func selection(_ layout: Layout) throws -> Step {
        try step("selectFrames", [layout.changes[0], layout.selection, 0, 0, layout.request], threads: Self.one, threadgroup: Self.one)
    }

    /// What all outputs between the same frames share. `levels`: of a region.
    mutating func features(_ levels: [Layout.RegionLevel], _ layout: Layout, _ weights: NetworkWeights) throws -> [Step] {
        try Network.blocks.enumerated().map { index, block in
            let (level, part) = (layout.levels[index], levels[index])
            return try blocks(
                "convolveFeatures_\(block.channels / 2)",
                [0, level.featureSums, weights.address(.input(block: index)), part.extent, layout.selection, level.frames[0]],
                part.halfSize, count: block.channels / 32, isBarrier: index == Network.blocks.count - 1
            )
        }
    }

    /// `levels`: of a region.
    mutating func network(_ levels: [Layout.RegionLevel], _ layout: Layout, _ weights: NetworkWeights) throws -> [Step] {
        var steps: [Step] = []
        for (index, block) in Network.blocks.enumerated() {
            let (level, part, channels) = (layout.levels[index], levels[index], block.channels)
            let before = index == 0 ? 0 : layout.levels[index - 1].output
            steps.append(try pixels(
                index == 0 ? "gather" : "gatherWarped", [before, level.gathered, 0, part.extent, layout.selection, level.frames[0]], part.size
            ))
            steps.append(try blocks(
                "convolveInput_\(channels / 2)",
                [level.gathered, level.half, weights.address(.input(block: index)), part.extent, level.featureSums],
                part.halfSize, count: channels / 32
            ))
            steps.append(try blocks(
                "convolve_\(channels / 2)_\(channels)", [level.half, level.quarter, weights.address(.body(block: index)), part.quarterSizeConstant],
                part.quarterSize, count: channels / 16
            ))
            for residual in 0..<Network.residuals {
                steps += try self.residual(channels, weights.address(.residual(block: index, index: residual)), level, part, layout)
            }
            steps.append(try blocks(
                "upsampleBlock_\(channels)", [level.quarter, level.output, weights.address(.output(block: index)), part.quarterSizeConstant],
                part.quarterSize, count: 4 * block.outputSlices
            ))
        }
        steps.append(try pixels("storeFlow", [layout.levels[2].output, 0, 0, levels[2].sizeConstant], levels[2].size))
        return steps
    }

    private mutating func residual(_ channels: Int, _ weights: UInt64, _ level: Layout.Level, _ part: Layout.RegionLevel, _ layout: Layout) throws -> [Step] {
        let size = part.quarterSize
        let slices = channels / 4
        let simdgroups = 8
        return [
            try step(
                "residualTransform_\(channels)", [level.quarter, layout.coefficients, 0, part.quarterSizeConstant],
                threads: MTLSize(width: slices, height: (size.width + 1) / 2, depth: (size.height + 1) / 2),
                threadgroup: MTLSize(width: slices, height: 4, depth: 1)
            ),
            try step(
                "residualMultiply_\(channels)", [layout.coefficients, level.quarter, weights, part.quarterSizeConstant],
                threads: MTLSize(width: Layout.tileCount(size) / 16 * 32 * simdgroups, height: channels / 16, depth: 1),
                threadgroup: MTLSize(width: 32 * simdgroups, height: 1, depth: 1)
            ),
        ]
    }

    /// One step for each plane, all at once.
    mutating func planes(_ function: String, _ layout: Layout, picture: PixelSize, source: SourceLayout) throws -> [Step] {
        let chroma = PixelSize(
            width: (picture.width + Int(source.chromaScale.x) - 1) / Int(source.chromaScale.x),
            height: (picture.height + Int(source.chromaScale.y) - 1) / Int(source.chromaScale.y)
        )
        return try (0..<(source.isTriPlanar ? 3 : 2)).map { plane in
            try pixels(function, [0, 0, 0, layout.planeGeometry[min(plane, 1)], layout.selection], plane == 0 ? picture : chroma, isBarrier: false)
        }
    }

    // MARK: Threads

    /// A thread for each pixel, or for each `half4` of it.
    private mutating func pixels(_ function: String, _ buffers: [UInt64], _ size: PixelSize, slices: Int = 1, isBarrier: Bool = true) throws -> Step {
        let threads = slices == 1
            ? (MTLSize(width: size.width, height: size.height, depth: 1), MTLSize(width: 32, height: 8, depth: 1))
            : (MTLSize(width: slices, height: size.width, depth: size.height), MTLSize(width: slices, height: 32, depth: 2))
        return try step(function, buffers, threads: threads.0, threadgroup: threads.1, isBarrier: isBarrier)
    }

    /// A SIMD group for each 16 pixels of a row, `count` times.
    private mutating func blocks(_ function: String, _ buffers: [UInt64], _ size: PixelSize, count: Int, isBarrier: Bool = true) throws -> Step {
        try step(
            function, buffers,
            threads: MTLSize(width: (size.width + 15) / 16 * 32, height: size.height, depth: count),
            threadgroup: MTLSize(width: 32, height: 1, depth: 1), isBarrier: isBarrier
        )
    }

    private mutating func step(_ function: String, _ buffers: [UInt64], threads: MTLSize, threadgroup: MTLSize, isBarrier: Bool = true) throws -> Step {
        let pipeline = try pipelines[function] ?? {
            guard let compute = library.makeFunction(name: function) else { throw ModuleError(.failed, "no function \(function) in the library") }
            return try library.device.makeComputePipelineState(function: compute)
        }()
        pipelines[function] = pipeline
        // The matrices are for SIMD groups of 32 threads, which every GPU of Apple has so far.
        guard pipeline.threadExecutionWidth == 32, pipeline.maxTotalThreadsPerThreadgroup >= threadgroup.width * threadgroup.height * threadgroup.depth else {
            throw ModuleError(.incompatible, "\(function) does not fit this GPU")
        }
        return Step(function: function, pipeline: pipeline, buffers: buffers, threads: threads, threadgroup: threadgroup, isBarrier: isBarrier)
    }
}
