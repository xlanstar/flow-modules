import FlowModuleSDK

/// The shape of DistilDRBA v2_lite.
enum Network {
    struct Block {
        /// Of the residual convolutions, at a quarter of the block's level; half as many in between.
        let channels: Int
        /// It reads besides the frames' features.
        let gathered: Int
        /// `half4` for each pixel of its output.
        let outputSlices: Int
    }

    /// Block n reads and writes level n: 1/16, 1/8, and 1/4 of the picture.
    static let blocks = [
        Block(channels: 192, gathered: 16, outputSlices: 4),
        Block(channels: 128, gathered: 64, outputSlices: 4),
        Block(channels: 96, gathered: 64, outputSlices: 2),
    ]
    static let residuals = 8
    /// Of a frame at a level: 16 features and the picture.
    static let frameChannels = 20
    static let featureChannels = 16
    /// Source frames an output needs.
    static let frameCount = 3
    static let thumbnailSize = 32
    /// Pixels of level 2 that a cell is across: what the blocks take in one pixel at a quarter of level 0.
    static let cellSize = 16
}

/// A part of the picture that the blocks compute, in cells.
struct Region: Equatable {
    var origin: SIMD2<Int32>
    var size: SIMD2<Int32>
}

/// The sizes the network works at for a picture.
struct NetworkSize {
    /// Pixels of the picture for each of a level's.
    let scales: [Int]
    /// Multiples of 4 on each axis, so that the convolutions of stride 2 come out even; the edge pixels repeat beyond the
    /// picture.
    let levels: [PixelSize]
    /// Pixels of the picture with that padding.
    let padded: PixelSize
    let cells: SIMD2<Int32>

    /// `isHalved`: at half the scale, as DistilDRBA recommends for 4K. By default for pictures over 1440 pixels high.
    init(_ picture: PixelSize, isHalved: Bool? = nil) {
        let isHalved = isHalved ?? (min(picture.width, picture.height) > 1440)
        let scales = isHalved ? [32, 16, 8] : [16, 8, 4]
        let multiple = scales[0] * 4
        let padded = PixelSize(
            width: (picture.width + multiple - 1) / multiple * multiple, height: (picture.height + multiple - 1) / multiple * multiple
        )
        self.scales = scales
        self.padded = padded
        cells = SIMD2(Int32(padded.width / multiple), Int32(padded.height / multiple))
        levels = scales.map { PixelSize(width: padded.width / $0, height: padded.height / $0) }
    }

    /// The sizes of regions there are steps for: fifths of the picture on each axis, up to two thirds of it all, and last the
    /// whole picture, as a larger region would save little.
    var regionSizes: [SIMD2<Int32>] {
        func parts(_ cells: Int32) -> [Int32] {
            (1...5).map { (cells * $0 + 4) / 5 }.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        }
        let sizes = parts(cells.y).flatMap { height in parts(cells.x).map { SIMD2($0, height) } }
        return sizes.filter { 3 * $0.x * $0.y <= 2 * cells.x * cells.y } + [cells]
    }

    /// The smallest region around `change` (pixels of level 2, `last` excluded), with two cells around it for what the
    /// blocks see of its surroundings: the index of its size in `sizes`, and its origin.
    func region(around change: (first: SIMD2<Int32>, last: SIMD2<Int32>), in sizes: [SIMD2<Int32>]) -> (size: Int, origin: SIMD2<Int32>) {
        let cell = Int32(Network.cellSize)
        let first = (change.first / cell &- 2).clamped(lowerBound: .zero, upperBound: cells)
        let last = ((change.last &+ (cell - 1)) / cell &+ 2).clamped(lowerBound: .zero, upperBound: cells)
        var best = sizes.count - 1
        for index in sizes.indices where all(sizes[index] .>= last &- first) {
            if sizes[index].x * sizes[index].y < sizes[best].x * sizes[best].y { best = index }
        }
        return (best, pointwiseMin(first, cells &- sizes[best]))
    }
}
