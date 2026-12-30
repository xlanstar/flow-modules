import FlowModuleSDK
import FlowModuleSDKTesting

extension TestImage {
    /// A decoded luma plane.
    init(luma samples: [some BinaryInteger], size: PixelSize, bitDepth: Int) {
        let white = Float((1 << bitDepth) - 1)
        self.init(
            width: size.width, height: size.height, pixels: samples.map { SIMD4(repeating: Float($0) / white) },
            storage: .decoded(bitDepth: bitDepth)
        )
    }

    /// The picture of a luma plane without color.
    var gray: TestImage {
        TestImage(width: width, height: height, pixels: pixels.map { SIMD4($0.x, $0.x, $0.x, 1) })
    }

    /// Resized as mpv's `--scale=bilinear`, which undoes `offset`, a `NodeSpec.offset`.
    func resized(to size: PixelSize, offset: SIMD2<Double> = .zero) -> TestImage {
        /// The two texels around an output pixel's center, and the second's weight, which the GPU rounds to 1/256.
        func texels(_ position: Int, _ size: Int, _ count: Int, _ offset: Double) -> (Int, Int, Float) {
            let center = Float(((Double(position) + 0.5) / Double(size) - offset) * Double(count) - 0.5)
            let first = Int(center.rounded(.down))
            return (min(max(first, 0), count - 1), min(max(first + 1, 0), count - 1), ((center - Float(first)) * 256).rounded() / 256)
        }
        let columns = (0..<size.width).map { texels($0, size.width, width, offset.x) }
        let resized = (0..<size.height).flatMap { y in
            let (top, bottom, down) = texels(y, size.height, height, offset.y)
            return columns.map { left, right, across in
                let (upper, lower) = (top * width, bottom * width)
                return (pixels[upper + left] * (1 - across) + pixels[upper + right] * across) * (1 - down)
                    + (pixels[lower + left] * (1 - across) + pixels[lower + right] * across) * down
            }
        }
        return TestImage(width: size.width, height: size.height, pixels: resized)
    }
}
