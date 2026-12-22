@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

/// The modes' nodes against mpv running Anime4K's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: Goldens.shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst case, A+A (HQ) at 4x: 60.06 dB, and 4.11 steps of 8 bits at a sharp edge.
    static let minimumPSNR = 59.5
    static let maximumError = 4.5

    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(Goldens.shared)
    }

    @Test(arguments: Set(Anime4KShader.all.map(\.name)).sorted()) func shaderMatchesMPV(_ shader: String) throws {
        let nodes = try module.nodesByShader()
        // The downscalers bind what Clamp_Highlights saves, which leaves the picture as it was.
        let statistics = try #require(nodes["Clamp_Highlights"]).filter { $0.descriptor.savedTexture != nil && shader != "Clamp_Highlights" }
        try expectMatch("shader-\(shader)", statistics + #require(nodes[shader]))
    }

    @Test(arguments: Anime4KMode.official, ["1x", "1.5x", "2x", "3x", "4x"]) func modeMatchesMPV(_ mode: Anime4KMode, scale: String) throws {
        try expectMatch("mode-\(mode.name)-\(mode.quality)-\(scale)", module.nodes(mode.name, mode.quality))
    }

    /// Sizes that round, and mpv's own scaling after the last shader.
    @Test func oddSizeMatchesMPV() throws {
        try expectMatch("mode-A+A-HQ-odd", module.nodes("A+A", "HQ"))
    }

    private func expectMatch(_ id: String, _ nodes: [TestDisplayNode]) throws {
        let reference = try goldens.reference(id)
        var picture = try NodeGraph(nodes: nodes).render(goldens.source, output: reference.size).picture
        if picture.size != reference.size { picture = try scale(picture, to: reference.size) }
        var sum = 0.0
        var worst = 0.0
        for (pixel, expected) in zip(picture.pixels, reference.pixels) {
            // As mpv's screenshot.
            let difference = pixel.clamped(lowerBound: .zero, upperBound: .one) - expected
            for channel in 0..<3 {
                sum += Double(difference[channel] * difference[channel])
                worst = max(worst, Double(abs(difference[channel])) * 255)
            }
        }
        let psnr = 10 * log10(Double(reference.pixels.count * 3) / sum)
        print(String(format: "%@: %.2f dB, at most %.2f/255 off", id, psnr, worst))
        #expect(psnr >= Self.minimumPSNR)
        #expect(worst <= Self.maximumError)
    }

    /// mpv's `--scale=bilinear`, which a downscaler does too at any size its binding makes it run at.
    private func scale(_ picture: TestImage, to size: PixelSize) throws -> TestImage {
        let downscaler = try #require(module.nodesByShader()["AutoDownscalePre_x2"]?.first)
        let binding = TestImage(width: size.width * 2 / 3, height: size.height * 2 / 3)
        return try downscaler.render(picture, scaledSize: size, bindings: ["STATSMAX": binding])
    }
}

/// goldens/ of scripts/make-goldens.py.
struct Goldens {
    private struct Manifest: Decodable {
        struct Case: Decodable {
            let id: String
            let width: Int
            let height: Int
        }

        let width: Int
        let height: Int
        let cases: [Case]
    }

    static let shared = try? Self()

    private static let directory = URL(filePath: #filePath).appending(path: "../../../goldens").standardized

    let source: TestImage
    private let cases: [Manifest.Case]

    private init() throws {
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: Self.directory.appending(path: "cases.json")))
        cases = manifest.cases
        source = try Self.image("source.rgb24", UInt8.self, width: manifest.width, height: manifest.height)
    }

    /// mpv's picture of the case.
    func reference(_ id: String) throws -> TestImage {
        let golden = try #require(cases.first { $0.id == id }, "no golden \(id); run scripts/make-goldens.py")
        return try Self.image("\(id).rgb48", UInt16.self, width: golden.width, height: golden.height)
    }

    /// Raw RGB of little-endian integers, as RGBA with alpha 1.
    private static func image<Channel: FixedWidthInteger & UnsignedInteger & BitwiseCopyable>(
        _ file: String, _: Channel.Type, width: Int, height: Int
    ) throws -> TestImage {
        let data = try Data(contentsOf: directory.appending(path: file))
        let stride = MemoryLayout<Channel>.size
        try #require(data.count == width * height * 3 * stride, "\(file): wrong size")
        let pixels = data.withUnsafeBytes { bytes in
            (0..<width * height).map { pixel in
                var color = SIMD4<Float>(repeating: 1)
                for channel in 0..<3 {
                    let value = Channel(littleEndian: bytes.loadUnaligned(fromByteOffset: (pixel * 3 + channel) * stride, as: Channel.self))
                    color[channel] = Float(value) / Float(Channel.max)
                }
                return color
            }
        }
        return TestImage(width: width, height: height, pixels: pixels)
    }
}
