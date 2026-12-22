@testable import ArtCNN
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

/// Prints the GPU time per frame and the scratch memory of every shader, in a run of its own: `scripts/check.sh --benchmark`.
@MainActor
struct BenchmarkTests {
    @Test(.isBenchmark, .requiresMetal4)
    func gpuTimes() throws {
        let module = try ActiveModule()
        // Noise, as a constant picture might compress better.
        let source = TestImage(luma: (0..<1920 * 1080).map { _ in Int.random(in: 0...1023) }, size: PixelSize(width: 1920, height: 1080), bitDepth: 10)
        // The shaders take turns, so that other load on the GPU meets them alike.
        var times = ArtCNNShader.all.map { _ in [Duration]() }
        for _ in 0..<3 {
            for (index, shader) in ArtCNNShader.all.enumerated() {
                times[index] += try module.node(shader).gpuTimes(source, scaledSize: PixelSize(width: 3840, height: 2160), frames: 10)
            }
        }
        print("1080p to 2160p; with other load on the GPU, compare the minimum\nshader                    min ms  median ms  scratch MB")
        for (shader, times) in zip(ArtCNNShader.all, times) {
            let sorted = times.sorted().map { $0 / .milliseconds(1) }
            let name = "\(shader.quality) \(shader.variant)".padding(toLength: 25, withPad: " ", startingAt: 0)
            let textures = try module.node(shader).configure(source.size, scaledSize: PixelSize(width: 3840, height: 2160))
            print(name + String(format: "%7.2f%11.2f%12.0f", sorted[0], sorted[sorted.count / 2], textures.scratchMegabytes))
        }
    }
}
