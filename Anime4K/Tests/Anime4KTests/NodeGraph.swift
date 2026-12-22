@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

/// Runs an entry's nodes as Flow's Display Graph does at `main` and `pre-kernel`: hook by hook in their order, without
/// those whose `configure` throws.
@MainActor
struct NodeGraph {
    let nodes: [TestDisplayNode]

    /// `source` for a picture scaled to `output`: the picture before `scale`, and the ids of the nodes left out.
    func render(_ source: TestImage, output: PixelSize) throws -> (picture: TestImage, skipped: [String]) {
        var picture = source
        var saved: [String: TestImage] = [:]
        var skipped: [String] = []
        for hook in [Hook.main, .preKernel] {
            for node in nodes where node.descriptor.hook == hook {
                let bindings = saved.filter { node.descriptor.bindings.contains($0.key) }
                guard node.runs(picture, scaledSize: output, bindings: bindings) else {
                    skipped.append(node.id)
                    continue
                }
                let image = try node.render(picture, scaledSize: output, bindings: bindings)
                if let name = node.descriptor.savedTexture { saved[name] = image } else { picture = image }
            }
        }
        return (picture, skipped)
    }
}

extension Trait where Self == ConditionTrait {
    static var requiresMetal4: Self { .enabled(if: TestDisplayNode.supportsMetal4, "no Metal 4 GPU") }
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
