@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation

/// Runs the nodes of `render.display-nodes`' entries as Flow's Display Graph does at `main` and `pre-kernel`: hook by
/// hook in the order of the list, without the nodes whose `configure` throws. What an entry saved comes before what others
/// did (Flow's docs/architecture/rendering.md#紋理表).
@MainActor
struct NodeGraph {
    let entries: [[TestDisplayNode]]

    /// `source` for a picture scaled to `output`: the picture before `scale`, and the ids of the nodes left out.
    func render(_ source: TestImage, output: PixelSize) throws -> (picture: TestImage, skipped: [String]) {
        var picture = source
        var saved: [(entry: Int, name: String, image: TestImage)] = []
        var skipped: [String] = []
        for hook in [Hook.main, .preKernel] {
            for (entry, nodes) in entries.enumerated() {
                for node in nodes where node.descriptor.hook == hook {
                    var bindings: [String: TestImage] = [:]
                    for name in node.descriptor.bindings {
                        bindings[name] = (saved.last { $0.entry == entry && $0.name == name } ?? saved.last { $0.name == name })?.image
                    }
                    guard node.runs(picture, scaledSize: output, bindings: bindings) else {
                        skipped.append(node.id)
                        continue
                    }
                    let image = try node.render(picture, scaledSize: output, bindings: bindings)
                    if let name = node.descriptor.savedTexture { saved.append((entry, name, image)) } else { picture = image }
                }
            }
        }
        return (picture, skipped)
    }
}

extension TestDisplayNode {
    func configure(_ image: TestImage, scaledSize: PixelSize, bindings: [String: TestImage] = [:]) throws(ModuleError) -> NodeTextures {
        let context = NodeContext(
            hook: descriptor.hook, scaledSize: scaledSize, bindings: bindings.mapValues { NodeSpec(size: $0.size, pixelFormat: .rgba16Float) }
        )
        return try configure(input: NodeSpec(size: image.size, pixelFormat: .rgba16Float), context: context)
    }

    func runs(_ image: TestImage, scaledSize: PixelSize, bindings: [String: TestImage] = [:]) -> Bool {
        (try? configure(image, scaledSize: scaledSize, bindings: bindings)) != nil
    }
}

/// The module activated in a fake Flow.
@MainActor
struct ActiveModule {
    static let id = "dev.lanstar.anime4k"

    let host: TestHost
    let type: TestNodeType

    init() throws {
        host = try TestHost(Anime4KModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        guard let type = host.nodeType("mode") else { throw ModuleError(.failed, "no node type") }
        self.type = type
    }

    /// An entry's nodes.
    func nodes(_ mode: String, _ quality: String) throws -> [TestDisplayNode] {
        try type.make(["mode": .string(mode), "quality": .string(quality)])
    }

    /// Every node of the module once, by its shader's name; a shader at two hooks has two.
    func nodesByShader() throws -> [String: [TestDisplayNode]] {
        var nodes: [String: TestDisplayNode] = [:]
        for mode in Anime4KMode.official {
            for node in try self.nodes(mode.name, mode.quality) { nodes[node.id] = node }
        }
        return Dictionary(grouping: nodes.values) { String($0.id.split(separator: ".")[3]) }
    }
}
