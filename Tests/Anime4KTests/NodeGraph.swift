import FlowModuleSDK
import FlowModuleSDKTesting
import Metal

/// Runs registered nodes as Flow's Display Graph does at `main` and `pre-kernel`: in registration order within a hook,
/// each configured with the picture and the textures it binds and left out when `configure` throws, then run on the GPU
/// one pass at a time.
@MainActor
struct NodeGraph {
    let nodes: [TestDisplayNode]

    /// `source` (also NATIVE) through the nodes, for a picture scaled to `output`; the picture before `scale`, and the
    /// nodes left out.
    func render(_ source: any MTLTexture, output: PixelSize) throws -> (picture: any MTLTexture, skipped: [String]) {
        var picture = source
        var spec = NodeSpec(size: PixelSize(width: source.width, height: source.height), pixelFormat: .rgba16Float)
        var namespace: [String: (texture: any MTLTexture, spec: NodeSpec)] = ["NATIVE": (source, spec), "MAIN": (source, spec)]
        var skipped: [String] = []
        for hook in [Hook.main, .preKernel] {
            for node in nodes where node.descriptor.hook == hook {
                let bound = node.descriptor.bindings.compactMap { namespace[$0] }
                guard bound.count == node.descriptor.bindings.count else {
                    skipped.append(node.id)
                    continue
                }
                let context = NodeContext(
                    hook: hook,
                    scaledSize: output,
                    bindings: Dictionary(uniqueKeysWithValues: zip(node.descriptor.bindings, bound.map(\.spec)))
                )
                guard let textures = try? node.configure(input: spec, context: context) else {
                    skipped.append(node.id)
                    continue
                }
                let texture = try node.run(
                    input: Metal4NodeTexture(texture: picture),
                    textures: textures,
                    bindings: bound.map { Metal4NodeTexture(texture: $0.texture) }
                )
                if let saved = node.descriptor.savedTexture {
                    namespace[saved] = (texture, textures.output)
                } else {
                    (picture, spec) = (texture, textures.output)
                    if hook == .main { namespace["MAIN"] = (texture, textures.output) }
                }
            }
        }
        return (picture, skipped)
    }
}
