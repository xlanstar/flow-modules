@testable import SnapdragonGSR
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

/// Prints the GPU time per frame and the scratch memory of every node, in a run of its own: `scripts/check.sh --benchmark`.
@MainActor
struct BenchmarkTests {
    /// A node, and the height of the picture it upscales to 2160p.
    private struct Subject {
        let name: String
        let node: TestDisplayNode
        let height: Int

        var size: PixelSize { PixelSize(width: height * 16 / 9, height: height) }
    }

    @Test(.isBenchmark, .requiresMetal4)
    func gpuTimes() throws {
        let module = try ActiveModule()
        let scaled = PixelSize(width: 3840, height: 2160)
        let subjects = try SGSRNode.Variant.allCases.map { Subject(name: "SGSR \($0.rawValue)", node: try module.node($0), height: 1080) }
            + QuickSRNetShader.all.map { Subject(name: $0.name, node: try module.node($0), height: 2160 / $0.scale) }
        // Noise, as a constant picture might compress better, and as Snapdragon GSR then sharpens every pixel.
        let sources = Dictionary(uniqueKeysWithValues: Set(subjects.map(\.height)).map { height in
            let size = PixelSize(width: height * 16 / 9, height: height)
            let pixels = (0..<size.width * size.height).map { _ in SIMD4<Float>(.random(in: 0...1), .random(in: 0...1), .random(in: 0...1), 1) }
            return (height, TestImage(width: size.width, height: size.height, pixels: pixels))
        })
        // The nodes take turns, so that other load on the GPU meets them alike.
        var times = subjects.map { _ in [Duration]() }
        for _ in 0..<3 {
            for (index, subject) in subjects.enumerated() {
                times[index] += try subject.node.gpuTimes(#require(sources[subject.height]), scaledSize: scaled, frames: 10)
            }
        }
        print("To 2160p; with other load on the GPU, compare the minimum\nnode         from    min ms  median ms  scratch MB")
        for (subject, times) in zip(subjects, times) {
            let sorted = times.sorted().map { $0 / .milliseconds(1) }
            let name = subject.name.padding(toLength: 12, withPad: " ", startingAt: 0)
            let textures = try subject.node.configure(subject.size, scaledSize: scaled)
            print(name + String(format: "%4dp%10.2f%11.2f%12.0f", subject.height, sorted[0], sorted[sorted.count / 2], textures.scratchMegabytes))
        }
    }
}
