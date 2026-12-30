@testable import FSRCNNX
import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

private let shared = Goldens(testFile: #filePath)

/// The shaders against mpv running FSRCNNX's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst cases: x2_8-0-4-1 of 10 bits at the border, 62.01 dB, and 1.00 steps of 8 bits.
    static let minimumPSNR = 61.5
    static let maximumError = 1.2
    /// Output pixels from an edge that the six convolutions reach from outside the picture.
    static let border = 14

    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
    }

    @Test(arguments: FSRCNNXShader.all, ["8bit", "10bit"]) func shaderMatchesMPV(_ shader: FSRCNNXShader, source: String) throws {
        try expectMatch(shader, source, "2x")
    }

    /// mpv then scales the doubled picture to the output.
    @Test(arguments: FSRCNNXShader.all.filter { ["HQ", "Fast"].contains($0.model) }, [("8bit", "1.5x"), ("10bit", "3x"), ("8bit", "odd"), ("odd", "2x")])
    func sizeMatchesMPV(_ shader: FSRCNNXShader, _ size: (source: String, output: String)) throws {
        try expectMatch(shader, size.source, size.output)
    }

    /// Every pixel is at an edge, most at several; mpv scales the output up by over 30.
    @Test(arguments: FSRCNNXShader.all.filter { ["HQ", "Fast"].contains($0.model) }, ["1x1", "2x1", "1x2", "5x4"])
    func tinyPictureMatchesMPV(_ shader: FSRCNNXShader, size: String) throws {
        let reference = try goldens.reference("\(shader.name)-\(size)")
        let picture = try module.node(shader).render(luma(size), scaledSize: reference.size).gray
        let difference = PictureDifference(picture.resized(to: reference.size), reference)
        print("\(shader.name)-\(size): \(difference)")
        // At worst 0.79.
        #expect(difference.largest <= 1.0)
    }

    private func expectMatch(_ shader: FSRCNNXShader, _ source: String, _ output: String) throws {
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
        #expect(border.largest <= Self.maximumError)
    }

    private func luma(_ source: String) throws -> TestImage {
        let size = try goldens.size("source-\(source)")
        let (file, count) = ("source-\(source).luma", size.width * size.height)
        return source == "10bit"
            ? try TestImage(luma: goldens.samples(file, UInt16.self, count: count), size: size, bitDepth: 10)
            : try TestImage(luma: goldens.samples(file, UInt8.self, count: count), size: size, bitDepth: 8)
    }
}
