@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

/// Prints the GPU time per frame of every mode, the sum of its nodes', in a run of its own: `scripts/check.sh --benchmark`.
@MainActor
struct BenchmarkTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BENCHMARK"] == "1", "run scripts/check.sh --benchmark"), .requiresMetal4)
    func gpuTimes() throws {
        let module = try ActiveModule()
        // Noise, as a constant picture might compress better.
        let pixels = (0..<1920 * 1080).map { _ in SIMD4<Float>.random(in: 0...1) }
        let source = TestImage(width: 1920, height: 1080, pixels: pixels)
        let output = PixelSize(width: 3840, height: 2160)
        // Of each mode's nodes, by id. The modes take turns, so that other load on the GPU meets them alike.
        var times = Anime4KMode.official.map { _ in [String: [Duration]]() }
        for _ in 0..<3 {
            for (index, mode) in Anime4KMode.official.enumerated() {
                _ = try NodeGraph(nodes: module.nodes(mode.name, mode.quality)).render(source, output: output) { node, picture, bindings in
                    times[index][node.id, default: []] += try node.gpuTimes(
                        picture, sourceSize: source.size, scaledSize: output, bindings: bindings, frames: 20
                    )
                }
            }
        }
        print("1080p to 2160p; with other load on the GPU, compare the minimum\nmode          min ms  median ms")
        for (mode, nodes) in zip(Anime4KMode.official, times) {
            let sorted = nodes.values.map { $0.sorted() }
            let sums = [sorted.map { $0[0] }, sorted.map { $0[$0.count / 2] }].map { $0.reduce(.zero, +) / .milliseconds(1) }
            print("\(mode.name) (\(mode.quality))".padding(toLength: 12, withPad: " ", startingAt: 0) + String(format: "%8.2f%11.2f", sums[0], sums[1]))
        }
    }
}
