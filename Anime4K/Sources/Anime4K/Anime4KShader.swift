import FlowModuleSDK

/// The passes of an Anime4K shader at one hook, as a node runs them. `Catalog.swift` has the CNNs.
struct Anime4KShader: Sendable {
    /// The GLSL file's name without `Anime4K_`.
    let name: String
    var hook = Hook.main
    var output = Anime4KOutput.input
    var outputFormat = TextureFormat.rgba16Float
    /// Read as `PassTexture.binding`.
    var binding: String?
    var savedTexture: String?
    /// Each of the input's size.
    var scratch: [TextureFormat] = []
    /// Of the input's grid, whose last kernel writes four pixels a thread in an upscaler; else the last is of the
    /// output's, as that may be a drawable of another size.
    let dispatches: [Dispatch]

    var id: String { hook == .preKernel ? "\(name).pre-kernel" : name }

    /// All of them; a shader at two hooks twice.
    static let all = handwritten + cnns

    private static let handwritten = [
        Anime4KShader(name: "Clamp_Highlights", outputFormat: .r16Float, savedTexture: statistics, scratch: [.r16Float], dispatches: [
            Dispatch(function: "clamp_highlights_0", textures: [.input, .scratch(0)]),
            Dispatch(function: "clamp_highlights_1", textures: [.scratch(0), .output], grid: .output),
        ]),
        Anime4KShader(name: "Clamp_Highlights", hook: .preKernel, binding: statistics, dispatches: [
            Dispatch(function: "clamp_highlights_2", textures: [.input, .binding, .output], grid: .output),
        ]),
        Anime4KShader(name: "AutoDownscalePre_x2", output: .reduced(divisor: 1), dispatches: [
            Dispatch(function: "resample", textures: [.input, .output], grid: .output),
        ]),
        Anime4KShader(name: "AutoDownscalePre_x4", output: .reduced(divisor: 2), dispatches: [
            Dispatch(function: "resample", textures: [.input, .output], grid: .output),
        ]),
    ]
    private static let statistics = "STATSMAX"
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
