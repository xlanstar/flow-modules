@testable import ArtCNN
import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

private let shared = Goldens(testFile: #filePath)

/// The shaders against mpv running ArtCNN's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst case, C4F32_DN of 10 bits: 55.37 dB, and 3.36 steps of 8 bits. Most of it is mpv's own
    /// rounding: from the same network in 32 bits, mpv is 56 to 59 dB off, this module 62 to 65.
    static let minimumPSNR = 55.0
    static let maximumError = 3.7
    /// Output pixels from an edge that the seven convolutions reach from outside the picture.
    static let border = 14
    /// There at worst 55.96 dB and 2.37.
    static let maximumBorderError = 2.6

    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
    }

    @Test(arguments: ArtCNNShader.all, ["8bit", "10bit"]) func shaderMatchesMPV(_ shader: ArtCNNShader, source: String) throws {
        try expectMatch(shader, source, "2x")
    }

    /// mpv then scales the doubled picture to the output.
    @Test(arguments: ArtCNNShader.all.filter { $0.variant == "Neutral" }, [("8bit", "1.5x"), ("10bit", "3x"), ("8bit", "odd"), ("odd", "2x")])
    func sizeMatchesMPV(_ shader: ArtCNNShader, _ size: (source: String, output: String)) throws {
        try expectMatch(shader, size.source, size.output)
    }

    /// Every pixel is at an edge, most at several; mpv scales the output up by over 30.
    @Test(arguments: ArtCNNShader.all.filter { $0.variant == "Neutral" }, ["1x1", "2x1", "1x2", "5x4"])
    func tinyPictureMatchesMPV(_ shader: ArtCNNShader, size: String) throws {
        let reference = try goldens.reference("\(shader.name)-\(size)")
        let picture = try module.node(shader).render(luma(size), scaledSize: reference.size).gray
        let difference = PictureDifference(picture.resized(to: reference.size), reference)
        print("\(shader.name)-\(size): \(difference)")
        // At worst 1.53.
        #expect(difference.largest <= 1.8)
    }

    private func expectMatch(_ shader: ArtCNNShader, _ source: String, _ output: String) throws {
        let id = "\(shader.name)-\(source)-\(output)"
        let reference = try goldens.reference(id)
        var picture = try module.node(shader).render(luma(source), scaledSize: reference.size).gray
        if picture.size != reference.size { picture = picture.resized(to: reference.size) }
        let (width, height) = (reference.width, reference.height)
        // Apart, as the few pixels at the edges would not show in the PSNR of all.
        let isInner = { x, y in
            min(x, y) >= Self.border && x < width - Self.border && y < height - Self.border
        }
        let inside = PictureDifference(picture, reference, where: isInner)
        print("\(id), inside: \(inside)")
        #expect(inside.psnr >= Self.minimumPSNR)
        #expect(inside.largest <= Self.maximumError)
        let border = PictureDifference(picture, reference) { !isInner($0, $1) }
        print("\(id), border: \(border)")
        #expect(border.psnr >= Self.minimumPSNR)
        #expect(border.largest <= Self.maximumBorderError)
    }

    private func luma(_ source: String) throws -> TestImage {
        let size = try goldens.size("source-\(source)")
        let (file, count) = ("source-\(source).luma", size.width * size.height)
        return source == "10bit"
            ? try TestImage(luma: goldens.samples(file, UInt16.self, count: count), size: size, bitDepth: 10)
            : try TestImage(luma: goldens.samples(file, UInt8.self, count: count), size: size, bitDepth: 8)
    }
}
