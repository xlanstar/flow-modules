@testable import SnapdragonGSR
import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

private let shared = Goldens(testFile: #filePath)

/// The nodes against mpv running mpv_PlayKit's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
    }

    // MARK: Snapdragon GSR

    /// Just outside the worst case, 62.85 dB. Single pixels may be up to 46 steps of 8 bits off, where rounding decides
    /// whether the texels differ by the threshold.
    static let minimumSharpenedPSNR = 62.0

    @Test(arguments: SGSRNode.Variant.allCases, [
        ("8bit", "2x"), ("deep", "2x"), ("8bit", "1.5x"), ("deep", "3x-tie-break"), ("8bit", "odd"), ("odd", "2x"), ("5x4", ""),
    ]) func sgsrMatchesMPV(_ variant: SGSRNode.Variant, _ size: (source: String, output: String)) throws {
        try expectMatch(variant, source: size.source, size.output, module.node(variant))
    }

    @Test(arguments: SGSRNode.Variant.allCases, [("sharp", 6.0, 2.0), ("smooth", 1, 0)])
    func sgsrParametersMatchMPV(_ variant: SGSRNode.Variant, _ parameters: (name: String, sharpness: Double, threshold: Double)) throws {
        let node = try module.node(variant, sharpness: parameters.sharpness, threshold: parameters.threshold)
        try expectMatch(variant, source: "8bit", parameters.name, node)
    }

    /// The original at 3x, but for the pixels at a texel's center, where its rounding chooses the texels (`tie_break` in
    /// SGSR.metal): with them 45.00 dB.
    @Test(arguments: SGSRNode.Variant.allCases) func sgsrMatchesMPVAwayFromTies(_ variant: SGSRNode.Variant) throws {
        try expectMatch(variant, source: "deep", "3x", module.node(variant)) { x, y in x % 3 != 1 && y % 3 != 1 }
    }

    private func expectMatch(
        _ variant: SGSRNode.Variant, source: String, _ output: String, _ node: TestDisplayNode,
        where includes: (_ x: Int, _ y: Int) -> Bool = { _, _ in true }
    ) throws {
        let id = [variant.rawValue, source, output].filter { !$0.isEmpty }.joined(separator: "-")
        let reference = try goldens.reference(id)
        var picture = try node.render(variant == .rgb ? rgb(source) : luma(source), scaledSize: reference.size)
        if variant == .luma { picture = picture.gray }
        let difference = PictureDifference(picture, reference, where: includes)
        print("\(id): \(difference)")
        #expect(difference.psnr >= Self.minimumSharpenedPSNR)
    }

    // MARK: QuickSRNet

    /// How close the networks come to mpv: just outside the worst cases.
    struct Tolerance {
        /// mpv running the GLSL in single precision: 57.98 dB, and 2.49 steps of 8 bits in one of 8.
        static let single = Tolerance(minimumPSNR: 57.5, maximumError: 3)
        /// The GLSL as it is, in half precision, whose rounding the large weights raise: at their own scale mpv's pictures
        /// are only 49.48 to 54.57 dB from the networks computed in 64 bits (scripts/measure-precision.py), so an exact port
        /// would not come to 55 dB there either. 49.25 dB and 6.35 steps.
        static let half = Tolerance(minimumPSNR: 49, maximumError: 7)

        let minimumPSNR: Double
        let maximumError: Double
    }

    @Test(arguments: QuickSRNetShader.all, ["8bit", "odd"]) func networkMatchesMPVInSinglePrecision(_ shader: QuickSRNetShader, source: String) throws {
        try expectMatch(shader, source, "\(shader.name)-\(source)-single", .single)
    }

    @Test(arguments: QuickSRNetShader.all, ["8bit", "16bit", "odd"]) func networkMatchesMPV(_ shader: QuickSRNetShader, source: String) throws {
        try expectMatch(shader, source, "\(shader.name)-\(source)", .half)
    }

    /// mpv then scales the picture to the output.
    @Test(arguments: [
        ("small_x2", "1.5x"), ("medium_x2", "1.5x"), ("small_x3", "2.5x"), ("medium_x4", "3.5x"), ("small_x3", "odd"), ("medium_x3", "odd"),
    ]) func sizeMatchesMPV(name: String, output: String) throws {
        try expectMatch(shader(name), "8bit", "\(name)-8bit-\(output)", .half)
    }

    /// Every pixel is at an edge, most at several; mpv scales the output up by 16 and more.
    @Test(arguments: ["small_x4", "medium_x4"], ["1x1", "2x1", "1x2", "5x4"]) func tinyPictureMatchesMPV(name: String, size: String) throws {
        let reference = try goldens.reference("\(name)-\(size)")
        let picture = try module.node(shader(name)).render(rgb(size), scaledSize: reference.size)
        let difference = PictureDifference(picture.resized(to: reference.size), reference)
        print("\(name)-\(size): \(difference)")
        #expect(difference.largest <= Tolerance.half.maximumError)
    }

    private func shader(_ name: String) throws -> QuickSRNetShader {
        try #require(QuickSRNetShader.all.first { $0.name == name })
    }

    private func expectMatch(_ shader: QuickSRNetShader, _ source: String, _ id: String, _ tolerance: Tolerance) throws {
        let reference = try goldens.reference(id)
        var picture = try module.node(shader).render(rgb(source), scaledSize: reference.size)
        if picture.size != reference.size { picture = picture.resized(to: reference.size) }
        let (width, height) = (reference.width, reference.height)
        // Output pixels from an edge that the convolutions reach from outside the picture.
        let border = shader.dispatches.count * shader.scale
        // Apart, as the few pixels at the edges would not show in the PSNR of all.
        let isInner = { x, y in
            min(x, y) >= border && x < width - border && y < height - border
        }
        for (part, difference) in [
            ("inside", PictureDifference(picture, reference, where: isInner)),
            ("border", PictureDifference(picture, reference) { !isInner($0, $1) }),
        ] {
            print("\(id), \(part): \(difference)")
            #expect(difference.psnr >= tolerance.minimumPSNR)
            #expect(difference.largest <= tolerance.maximumError)
        }
    }

    // MARK: Sources

    /// Those of Shared/scripts/rgb_goldens.py.
    private func rgb(_ source: String) throws -> TestImage {
        let size = try goldens.size("source-\(source == "deep" ? "16bit" : source)")
        return ["16bit", "deep"].contains(source)
            ? try goldens.rgb("source-16bit.rgb48", UInt16.self, size: size)
            : try goldens.rgb("source-\(source).rgb24", UInt8.self, size: size)
    }

    /// Those of Shared/scripts/luma_goldens.py.
    private func luma(_ source: String) throws -> TestImage {
        let id = "gray/source-\(source == "deep" ? "10bit" : source)"
        let size = try goldens.size(id)
        return source == "deep"
            ? try TestImage(luma: goldens.samples("\(id).luma", UInt16.self, count: size.width * size.height), size: size, bitDepth: 10)
            : try TestImage(luma: goldens.samples("\(id).luma", UInt8.self, count: size.width * size.height), size: size, bitDepth: 8)
    }
}
