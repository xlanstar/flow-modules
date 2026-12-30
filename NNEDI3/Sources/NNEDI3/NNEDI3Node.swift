import FlowModuleSDK
import Metal

/// The number of neurons, and the samples the network reads around a new one: across the line between its two neighbors, and
/// along it.
struct NNEDI3Network: Sendable {
    static let neuronCounts = ["16", "32", "64", "128", "256"]
    static let windows = ["8x4", "8x6"]
    static let all = windows.flatMap { window in neuronCounts.map { NNEDI3Network(neurons: $0, window: window) } }

    let neurons: String
    let window: String

    /// The end of its kernels' names.
    var name: String { "\(neurons)_\(window)" }
}

/// The sides a plan doubles, with the kernels that do it.
final class DoubledSides: NodeState {
    let width: Bool
    let height: Bool
    let dispatches: DispatchList

    init(width: Bool, height: Bool, dispatches: DispatchList) {
        self.width = width
        self.height = height
        self.dispatches = dispatches
    }
}

/// Doubles the luma plane, each side that needs it.
final class NNEDI3Node: Metal4ShaderNode {
    let descriptor: NodeDescriptor
    private let host: ModuleHost
    private let both: DoubledSides
    private let height: DoubledSides
    private let width: DoubledSides

    init(network: NNEDI3Network, host: ModuleHost, bandCount: Int? = nil) {
        self.host = host
        let name = network.name
        // First the rows between the picture's, then every second column.
        both = DoubledSides(width: true, height: true, dispatches: DispatchList([
            Dispatch(function: "rows_between_\(name)", textures: [.input, .scratch(0)], margin: 2),
            Dispatch(function: "both_\(name)", textures: [.input, .scratch(0), .output], margin: 0),
        ], bandCount: bandCount))
        height = DoubledSides(width: false, height: true, dispatches: DispatchList([
            Dispatch(function: "height_\(name)", textures: [.input, .output], margin: 0),
        ]))
        width = DoubledSides(width: true, height: false, dispatches: DispatchList([
            Dispatch(function: "width_\(name)", textures: [.input, .output], margin: 0),
        ]))
        descriptor = NodeDescriptor(id: host.componentID(name), hook: .plane(.luma))
    }

    func configure(input: NodeSpec, context: NodeContext) throws -> NodeTextures {
        let (size, scaled) = (input.size, context.scaledSize)
        // `//!WHEN`, of each side's own pass.
        let sides = switch (Double(size.width) / Double(scaled.width) < 0.707106, Double(size.height) / Double(scaled.height) < 0.707106) {
        case (true, true): both
        case (false, true): height
        case (true, false): width
        case (false, false): throw ModuleError(.failed, "no upscaling needed")
        }
        let output = PixelSize(width: size.width * (sides.width ? 2 : 1), height: size.height * (sides.height ? 2 : 1))
        // Metal's largest texture before Apple10.
        guard max(output.width, output.height) <= 16384 else { throw ModuleError(.failed, "the picture is too large") }
        // `//!OFFSET`: a doubled side's first sample is the picture's, half an output pixel from where the output's would be.
        var offset = input.offset
        if sides.width { offset.x += 0.5 / Double(output.width) }
        if sides.height { offset.y += 0.5 / Double(output.height) }
        return NodeTextures(
            output: NodeSpec(size: output, pixelFormat: .r16Float, offset: offset),
            scratch: sides === both ? both.dispatches.scratch([.r16Float], for: size) : [],
            state: sides
        )
    }

    /// All of them, as only `configure` knows which run.
    func prepare(device: any MTLDevice) throws {
        for sides in [both, height, width] { try sides.dispatches.prepare(device: device, host: host) }
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4NodePass) {
        guard let sides = pass.state as? DoubledSides else { return }
        sides.dispatches.encode(encoder, pass: pass)
    }
}
