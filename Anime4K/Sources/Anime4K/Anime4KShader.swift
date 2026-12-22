import FlowModuleSDK

/// The passes of an Anime4K shader at one hook, as a node runs them. `Catalog.swift` has the CNNs.
package struct Anime4KShader: Sendable {
    /// The GLSL file's name without `Anime4K_`.
    let name: String
    var hook = Hook.main
    var output = Anime4KOutput.input
    /// Read as `Anime4KTexture.binding`, or only for its size.
    var binding: String?
    var savedTexture: String?
    /// Each of the input's size.
    var scratch: [ScratchTexture.Format] = []
    /// In order; each reads what earlier ones wrote.
    let dispatches: [Anime4KDispatch]

    package var id: String { hook == .preKernel ? "\(name).pre-kernel" : name }

    /// All of them; a shader at two hooks twice.
    static let all = handwritten + cnns

    private static let handwritten = [
        Anime4KShader(name: "Clamp_Highlights", savedTexture: statistics, scratch: [.r16Float], dispatches: [
            Anime4KDispatch(function: "clamp_highlights_0", textures: [.input, .scratch(0)]),
            Anime4KDispatch(function: "clamp_highlights_1", textures: [.scratch(0), .output]),
        ]),
        Anime4KShader(name: "Clamp_Highlights", hook: .preKernel, binding: statistics, dispatches: [
            Anime4KDispatch(function: "clamp_highlights_2", textures: [.input, .binding, .output]),
        ]),
        // For NATIVE's size they bind the first shader's texture, of the picture the mode starts from: to bind NATIVE
        // makes Flow merge the planes into it every frame.
        Anime4KShader(name: "AutoDownscalePre_x2", output: .reduced(divisor: 1), binding: statistics, dispatches: [
            Anime4KDispatch(function: "resample", textures: [.input, .output]),
        ]),
        Anime4KShader(name: "AutoDownscalePre_x4", output: .reduced(divisor: 2), binding: statistics, dispatches: [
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

package enum Anime4KTexture: Sendable {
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
    /// If it is scaled by over 1.2 and under 2 times `divisor` from its size at the first shader; the scaled size over
    /// `divisor`, which the next ×2 brings to the scaled size.
    case reduced(divisor: Double)

    /// Throws where the shader does not run.
    func size(input: PixelSize, original: PixelSize?, scaled: PixelSize) throws -> PixelSize {
        switch self {
        case .input:
            return input
        case .doubled:
            guard Self.scale(from: input, to: scaled, isWithin: 1.2, .infinity) else { throw ModuleError(.failed, "no upscaling needed") }
            return PixelSize(width: input.width * 2, height: input.height * 2)
        case .reduced(let divisor):
            guard let original, Self.scale(from: original, to: scaled, isWithin: 1.2 * divisor, 2 * divisor) else {
                throw ModuleError(.failed, "no downscaling needed")
            }
            return PixelSize(width: Int((Double(scaled.width) / divisor).rounded()), height: Int((Double(scaled.height) / divisor).rounded()))
        }
    }

    /// In both axes, bounds excluded, as mpv.
    private static func scale(from: PixelSize, to: PixelSize, isWithin minimum: Double, _ maximum: Double) -> Bool {
        [Double(to.width) / Double(from.width), Double(to.height) / Double(from.height)].allSatisfy { $0 > minimum && $0 < maximum }
    }
}

/// A combination Anime4K's instructions give.
package struct Anime4KMode: Sendable {
    /// E.g. `A+A`.
    package let name: String
    package let quality: String
    /// `Anime4KShader.name`s, in order.
    let shaders: [String]

    package var nodes: [Anime4KShader] {
        shaders.flatMap { name in Anime4KShader.all.filter { $0.name == name } }
    }
}
