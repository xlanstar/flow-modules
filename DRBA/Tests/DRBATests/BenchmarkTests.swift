@testable import DRBA
import FlowModuleSDK
import Foundation
import Metal
import Testing

/// Prints the GPU time and the memory, in a run of its own: `scripts/check.sh --benchmark`.
struct BenchmarkTests {
    @Test(.isBenchmark, .requiresMetal4)
    func gpuTimes() throws {
        print("P010; with other load on the GPU, compare the minimum\npicture       output ms: min  median   with a new frame: min  median   memory MB")
        for size in [PixelSize(width: 1920, height: 1080), PixelSize(width: 3840, height: 2160)] {
            let run = try InterpolatorRun(size: size, pixelFormat: .p010)
            let frames = try (0..<4).map { try run.upload(.moving(size, .p010, frame: $0)) }
            var (outputs, newFrames) = ([Double](), [Double]())
            for index in 0..<200 {
                // Three source frames for each position, of which one is new to the later half of an interval.
                let window = (0..<4).map { frames[(index + $0) % 4] }
                let indices = (0..<4).map { UInt64(index + $0) }
                try newFrames.append(run.run(window, indices: indices, position: 0.8))
                try outputs.append(run.run(window, indices: indices, position: 0.6))
            }
            // The first ones have more new frames.
            let sorted = [outputs, newFrames].map { $0.dropFirst().sorted() }
            let layout = run.interpolator.layout
            let memory = Double(layout.memory.length + layout.flow.allocatedSize + layout.mask.allocatedSize) / 1e6
            let weights = try Double(InterpolatorRun.weights.get().buffer.length) / 1e6
            print(String(
                format: "%4d x %4d %14.2f %7.2f %23.2f %7.2f %8.0f + %.0f weights", size.width, size.height,
                sorted[0][0], sorted[0][sorted[0].count / 2], sorted[1][0], sorted[1][sorted[1].count / 2], memory, weights
            ))
        }
    }
}

extension Planes {
    /// Waves that move by some pixels each frame.
    static func moving(_ size: PixelSize, _ pixelFormat: VideoPixelFormat, frame: Int) -> Planes {
        let white: Float = is8Bit(pixelFormat) ? 255 : 65535
        return Planes(size: size, pixelFormat: pixelFormat, samples: planes(of: pixelFormat, size: size).map { plane in
            let step = Float(size.width / plane.size.width)
            let across = (0..<plane.size.width).map { sin((Float($0) * step + Float(frame * 9)) / 23) }
            let down = (0..<plane.size.height).map { sin((Float($0) * step - Float(frame * 4)) / 31) }
            return down.flatMap { y in
                across.flatMap { x in repeatElement(UInt16((0.5 + 0.2 * x + 0.2 * y) * white), count: plane.components) }
            }
        })
    }
}
