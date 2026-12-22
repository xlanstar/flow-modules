import FlowModuleSDK

/// The passes of an Anime4K shader at one hook, as a node runs them. `Catalog.swift` has the CNNs.
struct Anime4KShader: Sendable {
    /// The GLSL file's name without `Anime4K_`.
    let name: String
    var hook = Hook.main
    var output = Anime4KOutput.input
    var outputFormat = TextureFormat.rgba16Float
    /// Read as `Anime4KTexture.binding`.
    var binding: String?
    var savedTexture: String?
    /// Each of the input's size.
    var scratch: [TextureFormat] = []
    /// In order; each reads what earlier ones wrote.
    let dispatches: [Anime4KDispatch]

    var id: String { hook == .preKernel ? "\(name).pre-kernel" : name }

    /// All of them; a shader at two hooks twice.
    static let all = handwritten + cnns

    private static let handwritten = [
        Anime4KShader(name: "Clamp_Highlights", outputFormat: .r16Float, savedTexture: statistics, scratch: [.r16Float], dispatches: [
            Anime4KDispatch(function: "clamp_highlights_0", textures: [.input, .scratch(0)]),
            Anime4KDispatch(function: "clamp_highlights_1", textures: [.scratch(0), .output]),
        ]),
        Anime4KShader(name: "Clamp_Highlights", hook: .preKernel, binding: statistics, dispatches: [
            Anime4KDispatch(function: "clamp_highlights_2", textures: [.input, .binding, .output]),
        ]),
        Anime4KShader(name: "AutoDownscalePre_x2", output: .reduced(divisor: 1), dispatches: [
            Anime4KDispatch(function: "resample", textures: [.input, .output]),
        ]),
        Anime4KShader(name: "AutoDownscalePre_x4", output: .reduced(divisor: 2), dispatches: [
            Anime4KDispatch(function: "resample", textures: [.input, .output]),
        ]),
    ]
    private static let statistics = "STATSMAX"
}

/// One kernel of `Shaders/`, with its textures from index 0 on.
struct Anime4KDispatch: Sendable {
    let function: String
    let textures: [Anime4KTexture]
}

enum Anime4KTexture: Sendable {
    case input
    case binding
    case scratch(Int)
    case output
}

/// `//!WHEN`, `//!WIDTH`, and `//!HEIGHT`: when a shader runs, and the size it writes.
enum Anime4KOutput: Sendable {
    /// Always; the input's size.
    case input
    /// If the picture is scaled by over 1.2; twice the input.
    case doubled
    /// If the source (mpv's NATIVE, unless a node at a plane hook resized luma) is scaled by over 1.2 and under 2 times
    /// `divisor`; the scaled size over `divisor`, which the next ×2 brings to the scaled size.
    case reduced(divisor: Double)

    /// Throws where the shader does not run.
    func size(input: PixelSize, source: PixelSize, scaled: PixelSize) throws -> PixelSize {
        switch self {
        case .input:
            return input
        case .doubled:
            guard Self.scale(from: input, to: scaled, isWithin: 1.2, .infinity) else { throw ModuleError(.failed, "no upscaling needed") }
            return PixelSize(width: input.width * 2, height: input.height * 2)
        case .reduced(let divisor):
            guard Self.scale(from: source, to: scaled, isWithin: 1.2 * divisor, 2 * divisor) else { throw ModuleError(.failed, "no downscaling needed") }
            return PixelSize(width: Int((Double(scaled.width) / divisor).rounded()), height: Int((Double(scaled.height) / divisor).rounded()))
        }
    }

    /// In both axes, bounds excluded, as mpv.
    private static func scale(from: PixelSize, to: PixelSize, isWithin minimum: Double, _ maximum: Double) -> Bool {
        [Double(to.width) / Double(from.width), Double(to.height) / Double(from.height)].allSatisfy { $0 > minimum && $0 < maximum }
    }
}

/// A combination Anime4K's instructions give.
struct Anime4KMode: Sendable {
    /// E.g. `A+A`.
    let name: String
    let quality: String
    /// `Anime4KShader.name`s, in order.
    let shaders: [String]

    var nodes: [Anime4KShader] {
        shaders.flatMap { name in Anime4KShader.all.filter { $0.name == name } }
    }
}
