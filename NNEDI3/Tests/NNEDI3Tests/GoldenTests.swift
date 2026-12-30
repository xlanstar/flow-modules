@testable import NNEDI3
import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

private let shared = Goldens(testFile: #filePath)
/// Of what does not depend on the number of neurons.
private let windows = NNEDI3Network.all.filter { $0.neurons == "32" }

/// The networks against mpv running NNEDI3's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
@MainActor
@Suite(.enabled(if: shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4)
struct GoldenTests {
    /// Just outside the worst case, 0.99 steps of 8 bits, of 256 neurons with 8x6.
    static let maximumError = 1.2

    let module: ActiveModule
    let goldens: Goldens

    init() throws {
        module = try ActiveModule()
        goldens = try #require(shared)
    }

    /// The doubled picture itself.
    @Test(arguments: NNEDI3Network.all, ["8bit", "10bit"]) func networkMatchesMPV(_ network: NNEDI3Network, source: String) throws {
        try expectMatch(network, source, "\(source)-2x", hasOffset: false, minimumPSNR: 75.5)
    }

    @Test(arguments: windows) func oddPictureMatchesMPV(_ network: NNEDI3Network) throws {
        try expectMatch(network, "odd", "odd-2x", hasOffset: false, minimumPSNR: 75.5)
    }

    /// Every pixel is at an edge, most at several; mpv scales the output up by 160.
    @Test(arguments: windows, ["1x1", "2x1", "1x2", "5x4"]) func tinyPictureMatchesMPV(_ network: NNEDI3Network, size: String) throws {
        try expectMatch(network, size, size, hasOffset: false, minimumPSNR: 67)
    }

    /// mpv then scales the doubled picture to the output, and with it undoes the offset.
    @Test(arguments: windows, [("8bit", "aligned"), ("8bit", "1.5x"), ("10bit", "3x")])
    func scaledPictureMatchesMPV(_ network: NNEDI3Network, _ size: (source: String, output: String)) throws {
        try expectMatch(network, size.source, "\(size.source)-\(size.output)", hasOffset: true, minimumPSNR: 70)
    }

    /// Pixels that are not square: only one side is scaled enough to be doubled.
    @Test(arguments: windows, ["wide", "tall"]) func oneSideMatchesMPV(_ network: NNEDI3Network, side: String) throws {
        try expectMatch(network, side, side, hasOffset: true, minimumPSNR: 71)
    }

    /// `hasOffset`: the golden went through mpv's scaler with the shaders' offset. `minimumPSNR`: just below the test's
    /// worst case. The doubled pictures of full size would be at 78 to 79 dB with the network in 32 bits.
    private func expectMatch(_ network: NNEDI3Network, _ source: String, _ output: String, hasOffset: Bool, minimumPSNR: Double) throws {
        let id = "\(network.neurons)-\(network.window)-\(output)"
        let reference = try goldens.reference(id)
        let size = try goldens.size("source-\(source)")
        let node = try module.node(network)
        var picture = try node.render(luma(source, size: size), scaledSize: reference.size).gray
        let offset = try hasOffset ? node.configure(size, scaledSize: reference.size).output.offset : .zero
        if hasOffset || picture.size != reference.size { picture = picture.resized(to: reference.size, offset: offset) }
        let difference = PictureDifference(picture, reference)
        print("\(id): \(difference)")
        #expect(difference.psnr >= minimumPSNR)
        #expect(difference.largest <= Self.maximumError)
    }

    private func luma(_ source: String, size: PixelSize) throws -> TestImage {
        let (file, count) = ("source-\(source).luma", size.width * size.height)
        return source == "10bit"
            ? try TestImage(luma: goldens.samples(file, UInt16.self, count: count), size: size, bitDepth: 10)
            : try TestImage(luma: goldens.samples(file, UInt8.self, count: count), size: size, bitDepth: 8)
    }
}
