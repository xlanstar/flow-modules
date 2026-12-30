@testable import Ani4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

private let shared = Goldens(testFile: #filePath)

/// The shaders against mpv running Sirosky's GLSL (scripts/make-goldens.py writes goldens/; skipped without it), in 32
/// bits: inside the picture the fragment shaders; at its edges, outside which those repeat a layer's outermost texels,
/// the compute shaders (_CMP).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst case, AniSD: 58.60 dB, 2.87 steps of 8 bits, and at the edges 58.94 dB and 2.12; Ani4K v2 is
    /// 0.7 dB closer. mpv itself is 66 to 68 dB off from the same network in 32 bits.
    static let minimumPSNR = 58.0
    static let maximumError = 3.2
    static let maximumBorderError = 2.4

    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
    }

    @Test(arguments: Ani4KShader.all, ["8bit", "10bit"]) func shaderMatchesMPV(_ shader: Ani4KShader, source: String) throws {
        try expectMatch(shader, source, "2x")
    }

    /// mpv then scales the doubled picture to the output.
    @Test(arguments: Ani4KShader.all, [("8bit", "1.5x"), ("10bit", "3x"), ("8bit", "odd"), ("odd", "2x")])
    func sizeMatchesMPV(_ shader: Ani4KShader, _ size: (source: String, output: String)) throws {
        try expectMatch(shader, size.source, size.output)
    }

    /// Every pixel is at an edge, most at several; mpv scales the output up by over 30.
    @Test(arguments: Ani4KShader.all, ["1x1", "2x1", "1x2", "5x4"])
    func tinyPictureMatchesMPV(_ shader: Ani4KShader, size: String) throws {
        let reference = try goldens.reference("\(shader.name)_CMP-\(size)")
        let picture = try module.node(shader).render(luma(size), scaledSize: reference.size).gray
        let difference = PictureDifference(picture.resized(to: reference.size), reference)
        print("\(shader.name)-\(size): \(difference)")
        // At worst 1.78.
        #expect(difference.largest <= 2)
    }

    private func expectMatch(_ shader: Ani4KShader, _ source: String, _ output: String) throws {
        let id = "\(source)-\(output)"
        let reference = try goldens.reference("\(shader.name)-\(id)")
        let luma = try luma(source)
        var picture = try module.node(shader).render(luma, scaledSize: reference.size).gray
        if picture.size != reference.size { picture = picture.resized(to: reference.size) }
        let (width, height) = (reference.width, reference.height)
        // What the seven convolutions, and then the scaler, reach from outside the picture.
        let border = (8 * width + luma.width - 1) / luma.width
        // Apart, as the few pixels at the edges would not show in the PSNR of all.
        let isInner = { x, y in
            min(x, y) >= border && x < width - border && y < height - border
        }
        let inside = PictureDifference(picture, reference, where: isInner)
        print("\(shader.name)-\(id), inside: \(inside)")
        #expect(inside.psnr >= Self.minimumPSNR)
        #expect(inside.largest <= Self.maximumError)
        let edges = try PictureDifference(picture, goldens.reference("\(shader.name)_CMP-\(id)")) { !isInner($0, $1) }
        print("\(shader.name)-\(id), border: \(edges)")
        #expect(edges.psnr >= Self.minimumPSNR)
        #expect(edges.largest <= Self.maximumBorderError)
    }

    private func luma(_ source: String) throws -> TestImage {
        let size = try goldens.size("source-\(source)")
        let (file, count) = ("source-\(source).luma", size.width * size.height)
        return source == "10bit"
            ? try TestImage(luma: goldens.samples(file, UInt16.self, count: count), size: size, bitDepth: 10)
            : try TestImage(luma: goldens.samples(file, UInt8.self, count: count), size: size, bitDepth: 8)
    }
}
