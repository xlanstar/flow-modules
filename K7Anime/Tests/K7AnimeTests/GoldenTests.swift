@testable import K7Anime
import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

private let shared = Goldens(testFile: #filePath)

/// The shaders against mpv running k7_modernAnime's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst case, DT of 16 bits: 68.40 dB, and 0.81 steps of 8 bits in one of 8. mpv computes in half
    /// precision too.
    static let minimumPSNR = 67.5
    static let maximumError = 1.0
    /// Output pixels from an edge that the eight convolutions reach from outside the picture.
    static let border = 16

    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
    }

    @Test(arguments: K7AnimeShader.all, ["8bit", "16bit"]) func shaderMatchesMPV(_ shader: K7AnimeShader, source: String) throws {
        try expectMatch(shader, source, "2x")
    }

    /// mpv then scales the doubled picture to the output.
    @Test(arguments: K7AnimeShader.all, [("8bit", "1.5x"), ("16bit", "3x"), ("8bit", "odd"), ("odd", "2x")])
    func sizeMatchesMPV(_ shader: K7AnimeShader, _ size: (source: String, output: String)) throws {
        try expectMatch(shader, size.source, size.output)
    }

    /// Every pixel is at an edge, most at several; mpv scales the output up by over 30.
    @Test(arguments: K7AnimeShader.all, ["1x1", "2x1", "1x2", "5x4"])
    func tinyPictureMatchesMPV(_ shader: K7AnimeShader, size: String) throws {
        let reference = try goldens.reference("\(shader.variant)-\(size)")
        let picture = try module.node(shader).render(source(size), scaledSize: reference.size)
        let difference = PictureDifference(picture.resized(to: reference.size), reference)
        print("\(shader.variant)-\(size): \(difference)")
        // At worst 0.31.
        #expect(difference.largest <= 0.5)
    }

    private func expectMatch(_ shader: K7AnimeShader, _ source: String, _ output: String) throws {
        let id = "\(shader.variant)-\(source)-\(output)"
        let reference = try goldens.reference(id)
        var picture = try module.node(shader).render(self.source(source), scaledSize: reference.size)
        if picture.size != reference.size { picture = picture.resized(to: reference.size) }
        let (width, height) = (reference.width, reference.height)
        // Apart, as the few pixels at the edges would not show in the PSNR of all.
        let isInner = { x, y in
            min(x, y) >= Self.border && x < width - Self.border && y < height - Self.border
        }
        for (part, difference) in [
            ("inside", PictureDifference(picture, reference, where: isInner)),
            ("border", PictureDifference(picture, reference) { !isInner($0, $1) }),
        ] {
            print("\(id), \(part): \(difference)")
            #expect(difference.psnr >= Self.minimumPSNR)
            #expect(difference.largest <= Self.maximumError)
        }
    }

    private func source(_ source: String) throws -> TestImage {
        let size = try goldens.size("source-\(source)")
        return source == "16bit"
            ? try goldens.rgb("source-16bit.rgb48", UInt16.self, size: size)
            : try goldens.rgb("source-\(source).rgb24", UInt8.self, size: size)
    }
}
