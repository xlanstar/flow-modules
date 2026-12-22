import FlowModuleSDK
import FlowModuleSDKTesting
import Testing

/// `render`'s picture of noise is the same, bit by bit, in any number of bands: at sizes below, at, and just above the
/// two margins, odd ones, and one with room for bands.
@MainActor
func expectSameInBands(margin: Int, _ name: String, render: (_ picture: TestImage, _ bandCount: Int) throws -> TestImage) throws {
    var random = SystemRandomNumberGenerator()
    for height in [1, 2 * margin - 1, 2 * margin, 2 * margin + 1, 2 * margin + 2, 2 * margin + 7, 97, 128] {
        let pixels = (0..<33 * height).map { _ in SIMD4(SIMD3<Float>.random(in: 0...1, using: &random), 1) }
        let picture = TestImage(width: 33, height: height, pixels: pixels)
        let expected = try render(picture, 1)
        for bandCount in [2, 3, 5, 16] {
            #expect(try render(picture, bandCount).pixels == expected.pixels, "\(name), \(height) rows in \(bandCount) bands")
        }
    }
}
