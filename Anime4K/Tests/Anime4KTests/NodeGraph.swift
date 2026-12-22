@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation

/// Runs an entry's nodes as Flow's Display Graph does at `main` and `pre-kernel`: hook by hook in their order, without
/// those whose `configure` throws.
@MainActor
struct NodeGraph {
    let nodes: [TestDisplayNode]

    /// Calls `visit` with a node's picture and bindings before it renders.
    typealias Visit = (_ node: TestDisplayNode, _ picture: TestImage, _ bindings: [String: TestImage]) throws -> Void

    /// `picture`, with NATIVE of `nativeSize` (its own by default), for `output`: the picture before `scale`, and the ids
    /// of the nodes left out.
    func render(
        _ picture: TestImage, nativeSize: PixelSize? = nil, output: PixelSize, visit: Visit = { _, _, _ in }
    ) throws -> (picture: TestImage, skipped: [String]) {
        let nativeSize = nativeSize ?? picture.size
        var picture = picture
        var saved: [String: TestImage] = [:]
        var skipped: [String] = []
        for hook in [Hook.main, .preKernel] {
            for node in nodes where node.descriptor.hook == hook {
                let bindings = saved.filter { node.descriptor.bindings.contains($0.key) }
                guard node.runs(picture.size, nativeSize: nativeSize, scaledSize: output) else {
                    skipped.append(node.id)
                    continue
                }
                try visit(node, picture, bindings)
                let image = try node.render(picture, nativeSize: nativeSize, scaledSize: output, bindings: bindings)
                if let name = node.descriptor.savedTexture { saved[name] = image } else { picture = image }
            }
        }
        return (picture, skipped)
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
