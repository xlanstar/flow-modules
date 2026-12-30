import FlowModuleSDK

/// How to read the picture from a frame's planes.
struct SourceLayout {
    let isTriPlanar: Bool
    /// Luma pixels for each chroma one.
    let chromaScale: SIMD2<Float>
    /// The position of a chroma sample from the middle of its luma pixels, in luma pixels.
    let chromaOffset: SIMD2<Float>
    /// R', G', and B' from the samples Y', Cb, Cr as Metal reads them, and 1.
    let matrix: [SIMD4<Float>]

    /// The layouts it reads, preferred first.
    static let pixelFormats: [VideoPixelFormat] = [
        .nv12, .p010, .nv16, .p210, .nv24, .p410, .yuv420p, .yuv422p, .yuv444p, .yuv420p10, .yuv422p10, .yuv444p10,
    ]

    init(_ pixelFormat: VideoPixelFormat, color: ColorInfo, size: PixelSize) throws {
        // Matrix 0: the planes hold R'G'B'.
        guard Self.pixelFormats.contains(pixelFormat), color.matrix != 0 else { throw ModuleError(.failed, "it reads only Y'CbCr") }
        let scale: SIMD2<Float> = switch pixelFormat {
        case .nv12, .p010, .yuv420p, .yuv420p10: [2, 2]
        case .nv16, .p210, .yuv422p, .yuv422p10: [2, 1]
        default: [1, 1]
        }
        chromaScale = scale
        // H.273 Chroma420SampleLocType: left, center, top left, top, bottom left, bottom.
        let location = color.chromaLocation ?? 0
        chromaOffset = [
            scale.x == 2 && location % 2 == 0 ? -0.5 : 0,
            scale.y == 2 && location >= 2 ? (location < 4 ? -0.5 : 0.5) : 0,
        ]
        isTriPlanar = switch pixelFormat {
        case .yuv420p, .yuv422p, .yuv444p, .yuv420p10, .yuv422p10, .yuv444p10: true
        default: false
        }

        // One code of 8 bits as a sample.
        let code: Float = switch pixelFormat {
        case .p010, .p210, .p410: 4 * 64 / 65535
        case .yuv420p10, .yuv422p10, .yuv444p10: 4 / 65535
        default: 1 / 255
        }
        let is10Bit = code != 1 / 255
        let fullRange: Float = is10Bit ? 1023 / 4 : 255
        let (lumaRange, chromaRange, black): (Float, Float, Float) = color.range == .full ? (fullRange, fullRange, 0) : (219, 224, 16)
        let (y, c) = (1 / (code * lumaRange), 1 / (code * chromaRange))
        let (red, blue) = Self.lumaWeights(color.matrix, size: size)
        let green = 1 - red - blue
        matrix = [
            (cb: 0, cr: 2 * (1 - red)),
            (cb: -2 * blue * (1 - blue) / green, cr: -2 * red * (1 - red) / green),
            (cb: 2 * (1 - blue), cr: 0),
        ].map { (cb: Float, cr: Float) in
            SIMD4(y, c * cb, c * cr, -black / lumaRange - 128 / chromaRange * (cb + cr))
        }
    }

    /// Of R' and B' for a matrix of H.273; for the rare ones without such weights, those of the picture's size.
    private static func lumaWeights(_ matrix: UInt8, size: PixelSize) -> (red: Float, blue: Float) {
        switch matrix {
        case 1: (0.2126, 0.0722)
        case 4: (0.30, 0.11)
        case 5, 6: (0.299, 0.114)
        case 7: (0.212, 0.087)
        case 9, 10: (0.2627, 0.0593)
        default: size.width <= 1024 && size.height <= 576 ? (0.299, 0.114) : (0.2126, 0.0722)
        }
    }
}
