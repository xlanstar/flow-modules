import FlowModuleSDK
import Metal

/// Interpolates to `rate`.
// @unchecked Sendable: Flow calls `prepare` once, before anything that reads `interpolator`, and `encode` one at a time.
final class DRBANode: Metal4FilterNode, @unchecked Sendable {
    let id: String
    let pixelFormats = SourceLayout.pixelFormats
    /// The three frames nearest to an output.
    let window = FrameWindow(before: 1, after: 2)
    let passesInputFrames = true
    private let rate: OutputRate
    private let host: ModuleHost
    private var interpolator: FrameInterpolator?

    init(rate: OutputRate, host: ModuleHost) {
        id = host.componentID("interpolate")
        self.rate = rate
        self.host = host
    }

    func prepare(input: StreamSpec, device: any MTLDevice) throws -> StreamSpec {
        var output = input
        output.frameRate = try rate.rate(for: input.frameRate)
        let weights = try NetworkWeights(file: host.resourcesDirectory().appending(path: "v2_lite.weights"), device: device)
        interpolator = try FrameInterpolator(
            size: input.size, pixelFormat: input.pixelFormat, color: input.color, weights: weights, library: host.makeShaderLibrary(device: device)
        )
        return output
    }

    func encode(_ encoder: any MTL4ComputeCommandEncoder, pass: Metal4FramePass) {
        interpolator?.encode(
            encoder,
            position: pass.position,
            index: { pass.frame($0).index },
            input: { pass.frame($0).planes[$1] },
            output: { pass.output[$0] }
        )
    }

    var residencySet: (any MTLResidencySet)? { interpolator?.residencySet }
}
