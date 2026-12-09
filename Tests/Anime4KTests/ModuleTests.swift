@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

@MainActor
struct ModuleTests {
    static let modeA = ["Clamp_Highlights", "Restore_CNN_VL", "Upscale_CNN_x2_VL", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_M"]

    let host: TestHost

    init() throws {
        // A closure: passing flowModuleV0 itself would define flow_module_v0 again in the tests.
        host = try TestHost(entry: { FlowModuleSDK.entry(Anime4KModule.self, host: $0, module: $1, error: $2) }, resources: TestResources.directory())
        try host.activate()
    }

    func node(_ id: String) throws -> TestDisplayNode {
        try #require(host.displayNodes.first { $0.id == "dev.lanstar.anime4k.\(id)" })
    }

    func spec(_ width: Int, _ height: Int) -> NodeSpec {
        NodeSpec(size: PixelSize(width: width, height: height), pixelFormat: .rgba16Float)
    }

    @Test func registersModeAPassByPass() {
        let passes = [3, 17, 18, 1, 1, 9]
        let ids = zip(Self.modeA, passes).flatMap { name, count in (0..<count).map { "dev.lanstar.anime4k.\(name).\($0)" } }
        #expect(host.displayNodes.map(\.id) == ids)
    }

    @Test func descriptorsFollowTheDirectives() throws {
        let prefix = "dev.lanstar.anime4k."
        #expect(try node("Clamp_Highlights.0").descriptor == NodeDescriptor(
            id: prefix + "Clamp_Highlights.0", hook: .main, savedTexture: prefix + "Clamp_Highlights.STATSMAX"
        ))
        #expect(try node("Clamp_Highlights.1").descriptor == NodeDescriptor(
            id: prefix + "Clamp_Highlights.1", hook: .main, readsInput: false,
            bindings: [prefix + "Clamp_Highlights.STATSMAX"], savedTexture: prefix + "Clamp_Highlights.STATSMAX"
        ))
        #expect(try node("Clamp_Highlights.2").descriptor == NodeDescriptor(
            id: prefix + "Clamp_Highlights.2", hook: .preKernel, bindings: [prefix + "Clamp_Highlights.STATSMAX"]
        ))
        #expect(try node("Upscale_CNN_x2_M.8").descriptor == NodeDescriptor(
            id: prefix + "Upscale_CNN_x2_M.8", hook: .main, bindings: [prefix + "Upscale_CNN_x2_M.conv2d_last_tf"]
        ))
        // NATIVE only for //!WHEN.
        #expect(try node("AutoDownscalePre_x2.0").descriptor == NodeDescriptor(
            id: prefix + "AutoDownscalePre_x2.0", hook: .main, bindings: ["NATIVE"]
        ))
    }

    @Test func upscalesTwiceAboveOnePointTwo() throws {
        let last = try node("Upscale_CNN_x2_VL.17")
        let bindings = Dictionary(uniqueKeysWithValues: last.descriptor.bindings.map { ($0, spec(384, 216)) })
        let at2x = NodeContext(hook: .main, scaledSize: PixelSize(width: 768, height: 432), bindings: bindings)
        #expect(try last.configure(input: spec(384, 216), context: at2x) == spec(768, 432))
        let at1x = NodeContext(hook: .main, scaledSize: PixelSize(width: 384, height: 216), bindings: bindings)
        #expect(throws: ModuleError(.failed, "//!WHEN is false")) { try last.configure(input: spec(384, 216), context: at1x) }
    }

    @Test func downscalesBeforeTheLastUpscale() throws {
        let native = ["NATIVE": spec(384, 216)]
        let x2 = try node("AutoDownscalePre_x2.0")
        let x4 = try node("AutoDownscalePre_x4.0")
        let at1point5 = NodeContext(hook: .main, scaledSize: PixelSize(width: 576, height: 324), bindings: native)
        #expect(try x2.configure(input: spec(768, 432), context: at1point5) == spec(576, 324))
        #expect(throws: ModuleError.self) { try x4.configure(input: spec(768, 432), context: at1point5) }
        let at3x = NodeContext(hook: .main, scaledSize: PixelSize(width: 1152, height: 648), bindings: native)
        #expect(try x4.configure(input: spec(768, 432), context: at3x) == spec(576, 324))
        #expect(throws: ModuleError.self) { try x2.configure(input: spec(768, 432), context: at3x) }
    }

    @Test func needsTheMetalLibrary() throws {
        let without = try TestHost(entry: { FlowModuleSDK.entry(Anime4KModule.self, host: $0, module: $1, error: $2) })
        try without.activate()
        let context = NodeContext(hook: .main, scaledSize: PixelSize(width: 384, height: 216))
        #expect(throws: ModuleError.self) { try without.displayNodes[0].configure(input: spec(384, 216), context: context) }
    }

    @Test(.enabled(if: TestDisplayNode.supportsMetal4)) func releasesEverythingAfterDeactivation() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        for node in host.displayNodes {
            try node.prepare(device: device)
        }
        host.retire()
        #expect(host.displayNodes.isEmpty)
        while !host.isDestroyed {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(host.liveReferences == 0)
    }

    /// The Render thread's rule: `encode` allocates nothing, once prepared.
    @Test(.enabled(if: TestDisplayNode.supportsMetal4)) func encodeDoesNotAllocate() throws {
        let library = ShaderLibrary { try TestResources.directory() }
        let nodes = try Anime4KModule.nodes(mode: Anime4KModule.mode, library: library)
        let encoding = try EncodeHarness()
        for node in nodes {
            try node.prepare(device: encoding.device)
        }
        // A node at a time, in an encoder of its own: Metal's command stream itself grows now and then over dozens of
        // dispatches, which Flow allows.
        var allocating: [String: UInt64] = [:]
        for node in nodes {
            let allocations = try #require(try encoding.allocations { node.encode($0, pass: $1) }, "another malloc logger is installed")
            if allocations > 0 { allocating[node.descriptor.id] = allocations }
        }
        #expect(allocating.isEmpty)
    }
}
