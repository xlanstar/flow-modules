@testable import K7Anime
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
        let scaled = PixelSize(width: 3840, height: 2160)
        // Noise, as a constant picture might compress better.
        let source = TestImage(width: 1920, height: 1080, pixels: (0..<1920 * 1080).map { _ in SIMD4(.random(in: 0...1), .random(in: 0...1), .random(in: 0...1), 1) })
        // The shaders take turns, so that other load on the GPU meets them alike.
        var times = K7AnimeShader.all.map { _ in [Duration]() }
        for _ in 0..<3 {
            for (index, shader) in K7AnimeShader.all.enumerated() {
                times[index] += try module.node(shader).gpuTimes(source, scaledSize: scaled, frames: 10)
            }
        }
        print("1080p to 2160p; with other load on the GPU, compare the minimum\nshader      min ms  median ms  scratch MB")
        for (shader, times) in zip(K7AnimeShader.all, times) {
            let sorted = times.sorted().map { $0 / .milliseconds(1) }
            let name = shader.variant.padding(toLength: 11, withPad: " ", startingAt: 0)
            let textures = try module.node(shader).configure(source.size, scaledSize: scaled)
            print(name + String(format: "%7.2f%11.2f%12.0f", sorted[0], sorted[sorted.count / 2], textures.scratchMegabytes))
        }
    }
}
