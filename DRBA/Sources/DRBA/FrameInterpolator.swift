import FlowModuleSDK
import Metal

/// Pictures between the frames of a video by DistilDRBA v2_lite, for one size and layout. What it computes of a source
/// frame alone it keeps for the next outputs, by the frame's index.
final class FrameInterpolator {
    /// What `encode` reads and writes besides the frames.
    let residencySet: any MTLResidencySet
    let layout: Layout
    private let table: any MTL4ArgumentTable

    /// For each slot: the pictures and features of the frame in it.
    let frameSteps: [[Step]]
    /// By slot and the slot of the frame before.
    let comparisons: [[[Step]]]
    let selectionStep: Step
    /// Of the blocks, what depends only on the frames, for each of `Layout.regionSizes`.
    let featureSteps: [[Step]]
    /// The rest up to the flow and mask, for each of `Layout.regionSizes`.
    let networkSteps: [[Step]]
    let mergeSteps: [Step]
    let copySteps: [Step]

    /// Index of the frame in each slot, and of the frame before it that it was compared with.
    private var cached = SIMD3<UInt64>(repeating: none)
    private var compared = SIMD3<UInt64>(repeating: none)
    private static let none = UInt64.max
    /// The slots compared by the GPU in what it has not finished: `Layout.change` does not have them yet.
    private var isPending = SIMDMask<SIMD3<Int64>>(repeating: false)
    private let size: NetworkSize
    /// Of the last output that ran the blocks.
    private(set) var regionSize: Int
    /// The frames and the region's origin that `featureSteps` ran for.
    private var featureFrames = SIMD3<UInt64>(repeating: none)
    private var featureOrigin = SIMD2<Int32>.zero

    /// Compiles; `library` is DRBA.metallib. `isHalved`: other than what fits the size, for tests.
    init(
        size: PixelSize,
        pixelFormat: VideoPixelFormat,
        color: ColorInfo,
        weights: NetworkWeights,
        library: any MTLLibrary,
        isHalved: Bool? = nil
    ) throws {
        let device = library.device
        let source = try SourceLayout(pixelFormat, color: color, size: size)
        self.size = NetworkSize(size, isHalved: isHalved)
        let layout = try Layout(size: self.size, source: source, device: device)
        self.layout = layout
        var kernels = Kernels(library: library)
        frameSteps = try (0..<Network.frameCount).map { try kernels.frame(slot: $0, layout, weights) }
        comparisons = try (0..<Network.frameCount).map { slot in
            try (0..<Network.frameCount).map { try kernels.comparison(slot: slot, before: $0, layout) }
        }
        selectionStep = try kernels.selection(layout)
        featureSteps = try layout.regionLevels.map { try kernels.features($0, layout, weights) }
        networkSteps = try layout.regionLevels.map { try kernels.network($0, layout, weights) }
        regionSize = layout.regionSizes.count - 1
        mergeSteps = try kernels.planes("mergePlane", layout, picture: size, source: source)
        copySteps = try kernels.planes("copyPlane", layout, picture: size, source: source)

        let descriptor = MTL4ArgumentTableDescriptor()
        descriptor.maxBufferBindCount = 6
        descriptor.maxTextureBindCount = 5
        table = try device.makeArgumentTable(descriptor: descriptor)
        residencySet = try device.makeResidencySet(descriptor: MTLResidencySetDescriptor())
        residencySet.addAllocations([layout.memory, layout.flow, layout.mask, weights.buffer])
        residencySet.commit()
    }

    /// The picture at `position`, from 0 to below 1, between frame 0 and frame 1. The GPU has finished the one before.
    ///
    /// - Parameters:
    ///   - index: of the frames -1 to 2; the same index is the same frame, and the next frame has the next. At the start or
    ///     the end of a stream, the nearest frame repeats.
    ///   - input: plane of a frame.
    ///   - output: plane of the output.
    func encode(
        _ encoder: any MTL4ComputeCommandEncoder,
        position: Double,
        index: (_ frame: Int) -> UInt64,
        input: (_ frame: Int, _ plane: Int) -> any MTLTexture,
        output: (_ plane: Int) -> any MTLTexture
    ) {
        // The nearest frame is the middle one of three.
        let isLater = position >= 0.5
        let first = isLater ? 0 : -1
        let (middle, outer) = isLater ? (1, 0) : (0, 1)
        var isCopy = position <= 0 || index(middle) == index(outer)
        encoder.setArgumentTable(table)
        if !isCopy {
            isCopy = !encodeNetwork(encoder, first: first, time: Float(isLater ? position : 1 + position), index: index, input: input)
        }
        let steps = isCopy ? copySteps : mergeSteps
        for plane in steps.indices {
            table.setTexture(input(middle, plane).gpuResourceID, index: 2)
            table.setTexture(input(outer, plane).gpuResourceID, index: 3)
            table.setTexture(output(plane).gpuResourceID, index: 4)
            steps[plane].encode(encoder, table)
        }
    }

    /// Whether the output needs a merge: false if the interval is known to have a cut or no change.
    private func encodeNetwork(
        _ encoder: any MTL4ComputeCommandEncoder,
        first: Int,
        time: Float,
        index: (_ frame: Int) -> UInt64,
        input: (_ frame: Int, _ plane: Int) -> any MTLTexture
    ) -> Bool {
        isPending = SIMDMask(repeating: false)
        let needed = SIMD3(index(first), index(first + 1), index(first + 2))
        var slots = SIMD3<Int32>.zero
        for frame in 0..<Network.frameCount {
            var slot = (0..<Network.frameCount).first { cached[$0] == needed[frame] }
            if slot == nil {
                slot = (0..<Network.frameCount).first { !any(needed .== SIMD3(repeating: cached[$0])) }
                guard let slot else { return false }
                (cached[slot], compared[slot]) = (needed[frame], Self.none)
                table.setTexture(input(first + frame, 0).gpuResourceID, index: 0)
                table.setTexture(input(first + frame, 1).gpuResourceID, index: 1)
                table.setTexture(input(first + frame, layout.isTriPlanar ? 2 : 1).gpuResourceID, index: 2)
                for step in frameSteps[slot] { step.encode(encoder, table) }
            }
            slots[frame] = Int32(slot ?? 0)
        }
        for frame in 1..<Network.frameCount {
            let (slot, before) = (Int(slots[frame]), Int(slots[frame - 1]))
            guard slot != before, compared[slot] != needed[frame - 1] else { continue }
            compared[slot] = needed[frame - 1]
            isPending[slot] = true
            layout.resetChange(slot: slot)
            for step in comparisons[slot][before] { step.encode(encoder, table) }
        }
        // Of the interval's two frames, the later one.
        let slot = Int(slots[time < 1 ? 1 : 2])
        var (sizeIndex, origin) = (layout.regionSizes.count - 1, SIMD2<Int32>.zero)
        if !isPending[slot] {
            let change = layout.change(slot: slot)
            if change.isHeld { return false }
            (sizeIndex, origin) = size.region(around: (change.first, change.last), in: layout.regionSizes)
        }
        if sizeIndex != regionSize {
            regionSize = sizeIndex
            featureFrames = SIMD3(repeating: Self.none)
            encoder.fill(buffer: layout.memory, range: layout.blockPixels, value: 0)
            encoder.barrier(afterEncoderStages: .blit, beforeEncoderStages: .dispatch, visibilityOptions: .device)
        }
        layout.setRequest(time: time, slots: slots, region: Region(origin: origin, size: layout.regionSizes[sizeIndex]))
        table.setTexture(layout.flow.gpuResourceID, index: 0)
        table.setTexture(layout.mask.gpuResourceID, index: 1)
        selectionStep.encode(encoder, table)
        if featureFrames != needed || featureOrigin != origin {
            (featureFrames, featureOrigin) = (needed, origin)
            for step in featureSteps[sizeIndex] { step.encode(encoder, table) }
        }
        for step in networkSteps[sizeIndex] { step.encode(encoder, table) }
        return true
    }
}

/// A dispatch, with the buffers at each index.
struct Step {
    let function: String
    let pipeline: any MTLComputePipelineState
    let buffers: [UInt64]
    let threads: MTLSize
    let threadgroup: MTLSize
    /// Later ones read what it, or one before it, writes.
    var isBarrier = true

    func encode(_ encoder: any MTL4ComputeCommandEncoder, _ table: any MTL4ArgumentTable) {
        encoder.setComputePipelineState(pipeline)
        for index in buffers.indices where buffers[index] != 0 { table.setAddress(buffers[index], index: index) }
        encoder.dispatchThreads(threadsPerGrid: threads, threadsPerThreadgroup: threadgroup)
        if isBarrier { encoder.barrier(afterEncoderStages: .dispatch, beforeEncoderStages: .dispatch, visibilityOptions: .device) }
    }
}
