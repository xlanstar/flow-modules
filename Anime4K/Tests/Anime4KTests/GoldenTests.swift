@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

private let shared = Goldens(testFile: #filePath)

/// The modes' nodes against mpv running Anime4K's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst cases, both HQ at 4x: A+A, 66.20 dB, and C+A, 3.73 steps of 8 bits at a sharp edge.
    static let minimumPSNR = 65.5
    static let maximumError = 4.0

    let module: ActiveModule
    let goldens: Goldens
    let source: TestImage

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
        source = try goldens.rgb("source.rgb24", UInt8.self, size: goldens.size("source"))
    }

    @Test(arguments: Set(Anime4KShader.all.map(\.name)).sorted()) func shaderMatchesMPV(_ shader: String) throws {
        try expectMatch("shader-\(shader)", #require(module.nodesByShader()[shader]))
    }

    @Test(arguments: Anime4KMode.official, ["1x", "1.5x", "2x", "3x", "4x"]) func modeMatchesMPV(_ mode: Anime4KMode, scale: String) throws {
        try expectMatch("mode-\(mode.name)-\(mode.quality)-\(scale)", module.nodes(mode.name, mode.quality))
    }

    /// Sizes that round, and mpv's own scaling after the last shader.
    @Test func oddSizeMatchesMPV() throws {
        try expectMatch("mode-A+A-HQ-odd", module.nodes("A+A", "HQ"))
    }

    /// After ArtCNN doubled the luma, and with it NATIVE. Its picture is mpv's too, which ArtCNN's own tests compare.
    @Test(arguments: ["HQ", "Fast"]) func modeAfterArtCNNMatchesMPV(quality: String) throws {
        try expectMatch("artcnn-mode-A-\(quality)-3x", module.nodes("A", quality), of: goldens.reference("artcnn"))
    }

    private func expectMatch(_ id: String, _ nodes: [TestDisplayNode], of source: TestImage? = nil) throws {
        let reference = try goldens.reference(id)
        var picture = try NodeGraph(nodes: nodes).render(source ?? self.source, output: reference.size).picture
        if picture.size != reference.size { picture = try scale(picture, to: reference.size) }
        let difference = PictureDifference(picture, reference)
        print("\(id): \(difference)")
        #expect(difference.psnr >= Self.minimumPSNR)
        #expect(difference.largest <= Self.maximumError)
    }

    /// mpv's `--scale=bilinear`, which a downscaler does too for any NATIVE that makes it run.
    private func scale(_ picture: TestImage, to size: PixelSize) throws -> TestImage {
        let downscaler = try #require(module.nodesByShader()["AutoDownscalePre_x2"]?.first)
        let nativeSize = PixelSize(width: size.width * 2 / 3, height: size.height * 2 / 3)
        return try downscaler.render(picture, nativeSize: nativeSize, scaledSize: size)
    }
}
