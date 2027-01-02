@testable import DRBA
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

@Suite(.serialized)
struct InterpolatorTests {
    private let size = PixelSize(width: 200, height: 120)

    // MARK: Without a GPU

    @Test func worksOnMultiplesOfFour() {
        for (picture, isHalved) in [((1920, 1080), false), ((3840, 2160), true), ((2560, 1440), false), ((1080, 1920), false), ((1, 1), false), ((1001, 563), false)] {
            let picture = PixelSize(width: picture.0, height: picture.1)
            let size = NetworkSize(picture)
            #expect(size.scales == (isHalved ? [32, 16, 8] : [16, 8, 4]))
            for (level, scale) in zip(size.levels, size.scales) {
                #expect(level.width % 4 == 0 && level.height % 4 == 0)
                #expect(level.width * scale == size.padded.width && level.height * scale == size.padded.height)
            }
            #expect(size.padded.width >= picture.width && size.padded.width < picture.width + size.scales[0] * 4)
            #expect(size.padded.height >= picture.height && size.padded.height < picture.height + size.scales[0] * 4)
        }
    }

    @Test func findsTheRegionOfAChange() {
        for picture in [(1920, 1080), (3840, 2160), (1080, 1920), (200, 120), (1, 1)] {
            let size = NetworkSize(PixelSize(width: picture.0, height: picture.1))
            let (sizes, cell) = (size.regionSizes, Int32(Network.cellSize))
            #expect(sizes.last == size.cells)
            for y in stride(from: 0, to: size.cells.y * cell, by: 12) {
                for x in stride(from: 0, to: size.cells.x * cell, by: 12) {
                    for extent in [SIMD2<Int32>(4, 4), SIMD2(100, 20), SIMD2(1000, 1000)] {
                        let first = SIMD2(x, y)
                        let last = pointwiseMin(first &+ extent, size.cells &* cell)
                        let (index, origin) = size.region(around: (first, last), in: sizes)
                        let end = origin &+ sizes[index]
                        #expect(all(origin .>= 0) && all(end .<= size.cells))
                        // Two cells on each side, or up to the edge of the picture.
                        #expect(all(origin &* cell .<= pointwiseMax(first &- 2 * cell, .zero)))
                        #expect(all(end &* cell .>= pointwiseMin(last &+ 2 * cell, size.cells &* cell)))
                    }
                }
            }
        }
    }

    @Test func readsBlackWhiteAndGrayOfEachLayout() throws {
        for pixelFormat in SourceLayout.pixelFormats {
            let bits = Planes.is8Bit(pixelFormat) ? 8 : 10
            let shift = [.p010, .p210, .p410].contains(pixelFormat) ? 6 : 0
            for range in [ColorRange.limited, .full] {
                for matrix in [UInt8(1), 5, 9, 2] {
                    let layout = try SourceLayout(pixelFormat, color: ColorInfo(matrix: matrix, range: range), size: size)
                    let codes = range == .full ? (0, (1 << bits) - 1) : (16 << (bits - 8), 235 << (bits - 8))
                    for (code, expected) in [(codes.0, Float(0)), (codes.1, 1)] {
                        func sample(_ code: Int) -> Float { Float(code << shift) / (bits == 8 ? 255 : 65535) }
                        let value = SIMD4(sample(code), sample(128 << (bits - 8)), sample(128 << (bits - 8)), 1)
                        for row in layout.matrix { #expect(abs((row * value).sum() - expected) < 1e-4, "\(pixelFormat) \(range) \(matrix)") }
                    }
                }
            }
        }
        #expect(throws: ModuleError.self) { try SourceLayout(.nv12, color: ColorInfo(matrix: 0), size: size) }
        #expect(throws: ModuleError.self) { try SourceLayout(.gray, color: ColorInfo(matrix: 1), size: size) }
    }

    @Test func refusesOtherWeights() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "v2_lite", withExtension: "weights")))
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).weights")
        defer { try? FileManager.default.removeItem(at: file) }
        var other = data
        other[4] = 2
        for damaged in [Data(), data.prefix(100), data.prefix(data.count / 2), other] {
            try damaged.write(to: file)
            #expect(throws: ModuleError.self) { try NetworkWeights(file: file, device: device) }
        }
    }

    // MARK: Frames

    @Test(.requiresMetal4) func returnsTheInputFrameAtItsTime() throws {
        for pixelFormat in [VideoPixelFormat.nv12, .p010, .yuv420p] {
            let run = try InterpolatorRun(size: size, pixelFormat: pixelFormat)
            let pictures = (0..<4).map { Planes.moving(size, pixelFormat, frame: $0) }
            let frames = try pictures.map(run.upload)
            try run.run(frames, indices: [1, 2, 3, 4], position: 0)
            #expect(run.result().samples == pictures[1].samples)
            // No next frame.
            try run.run([frames[0], frames[1], frames[1], frames[1]], indices: [1, 2, 2, 2], position: 0.4)
            #expect(run.result().samples == pictures[1].samples)
            try run.run(frames, indices: [1, 2, 3, 4], position: 0.4)
            #expect(run.result().samples != pictures[1].samples)
        }
    }

    /// A square moves in front of a still background: the blocks compute the part around it, as they would the whole.
    @Test(.requiresMetal4, arguments: [VideoPixelFormat.nv12, .p010, .yuv420p]) func computesOnlyWhatChanges(_ pixelFormat: VideoPixelFormat) throws {
        let size = PixelSize(width: 1920, height: 1080)
        for corner in [(300, 200), (0, 0), (1700, 900)] {
            let pictures = (0..<4).map { Planes.moving(size, pixelFormat, frame: 0).withSquare(x: corner.0 + 8 * $0, y: corner.1 + 4 * $0) }
            let run = try InterpolatorRun(size: size, pixelFormat: pixelFormat)
            let frames = try pictures.map(run.upload)
            let whole = run.interpolator.layout.regionSizes.count - 1
            // The first output does not know yet what changes.
            for position in [0.6, 0.4] {
                try run.run(frames, indices: [1, 2, 3, 4], position: position)
                #expect(run.interpolator.regionSize == whole)
                let expected = run.result()
                try run.run(frames, indices: [1, 2, 3, 4], position: position)
                #expect(run.interpolator.regionSize < whole)
                let result = run.result()
                #expect(result.samples != pictures[position < 0.5 ? 1 : 2].samples)
                for (plane, reference) in zip(result.samples, expected.samples) {
                    var difference = Difference()
                    let range: Float = Planes.is8Bit(pixelFormat) ? 255 : 65535
                    for (value, other) in zip(plane, reference) { difference.add(Float(value) / range, Float(other) / range) }
                    #expect(difference.psnr >= 55, "\(corner) \(position): \(difference)")
                }
                // Others, so that the frames are new to the next position.
                try run.run(frames.reversed(), indices: [11, 12, 13, 14], position: 0.6)
            }
        }
    }

    /// Animation holds a drawing for two or three frames, which compression changes a little.
    @Test(.requiresMetal4, arguments: [VideoPixelFormat.nv12, .p010]) func repeatsAHeldFrame(_ pixelFormat: VideoPixelFormat) throws {
        let size = PixelSize(width: 640, height: 360)
        let held = Planes.moving(size, pixelFormat, frame: 1)
        var noisy = held
        let code: UInt16 = Planes.is8Bit(pixelFormat) ? 1 : 256
        noisy.samples[0] = held.samples[0].enumerated().map { $1 + ($0 % 3 == 0 ? code : 0) }
        let pictures = [Planes.moving(size, pixelFormat, frame: 0), held, noisy, Planes.moving(size, pixelFormat, frame: 2)]
        let run = try InterpolatorRun(size: size, pixelFormat: pixelFormat)
        let frames = try pictures.map(run.upload)
        // The first output of each position finds it on the GPU, the second one knows it.
        for (number, position) in [0.4, 0.4, 0.8, 0.8].enumerated() {
            try run.run(frames, indices: (1...4).map { UInt64(10 * (number / 2) + $0) }, position: position)
            #expect(run.result().samples == pictures[position < 0.5 ? 1 : 2].samples, "\(number)")
        }
        // The interval after it moves.
        try run.run([frames[1], frames[2], frames[3], frames[3]], indices: [12, 13, 14, 14], position: 0.4)
        #expect(run.result().samples != noisy.samples)
    }

    /// Edges and paddings larger than the picture: a still picture stays as it is.
    @Test(.requiresMetal4, arguments: [(2, 2), (3, 5), (17, 90), (66, 130), (640, 34)]) func fitsAnySize(width: Int, height: Int) throws {
        let size = PixelSize(width: width, height: height)
        for isHalved in [false, true] {
            let run = try InterpolatorRun(size: size, pixelFormat: .p010, isHalved: isHalved)
            let flat = Planes(size: size, pixelFormat: .p010, samples: Planes.planes(of: .p010, size: size).map {
                Array(repeating: 40000, count: $0.size.width * $0.size.height * $0.components)
            })
            let frame = try run.upload(flat)
            try run.run(Array(repeating: frame, count: 4), indices: [1, 2, 3, 4], position: 0.4)
            #expect(run.result().samples.allSatisfy { $0.allSatisfy { abs(Int($0) - 40000) <= 1 } })
        }
    }

    // MARK: Encoding

    @Test(.requiresMetal4) func usesEachKernelOfTheLibrary() throws {
        let run = try InterpolatorRun(size: size, pixelFormat: .p010)
        let interpolator = run.interpolator
        let steps = [
            interpolator.frameSteps[0], interpolator.comparisons[0][1], [interpolator.selectionStep], interpolator.featureSteps[0], interpolator.networkSteps[0], interpolator.mergeSteps, interpolator.copySteps,
        ].joined()
        #expect(try Set(InterpolatorRun.library.get().functionNames) == Set(steps.map(\.function)))
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer) func encodeDoesNotAllocate() throws {
        let run = try InterpolatorRun(size: size, pixelFormat: .p010)
        let frames = try (0..<4).map { try run.upload(.moving(size, .p010, frame: $0)) }
        let allocations = try AllocationCount()
        try run.run(frames, indices: [1, 2, 3, 4], position: 0.6)
        // Three new frames, as after a seek, take 96 dispatches, and Metal extends its own list at the 86th.
        try run.run(frames, indices: [11, 12, 13, 14], position: 0.6, counting: allocations)
        #expect(allocations.count <= 1)
        // One new frame, none, and the input frame.
        for (indices, position) in [([12, 13, 14, 15], 0.6), ([12, 13, 14, 15], 0.8), ([12, 13, 14, 15], 0)] as [([UInt64], Double)] {
            try run.run(frames, indices: indices, position: position, counting: allocations)
            #expect(allocations.count == 0, "\(indices) at \(position)")
        }
    }
}

extension Planes {
    /// A bright square of 120 luma pixels, on whole chroma samples of 4:2:0.
    fileprivate func withSquare(x: Int, y: Int) -> Planes {
        var planes = self
        for (index, plane) in Self.planes(of: pixelFormat, size: size).enumerated() where index == 0 {
            for row in y..<min(y + 120, size.height) {
                for column in x..<min(x + 120, size.width) { planes.samples[index][row * plane.size.width + column] = Self.is8Bit(pixelFormat) ? 220 : 220 * 256 }
            }
        }
        return planes
    }
}
