@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

@MainActor
struct ModuleTests {
    static let modeA = ["Clamp_Highlights", "Restore_CNN_VL", "Upscale_CNN_x2_VL", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_M"]
    static let prefix = "dev.lanstar.anime4k."

    let host: TestHost

    init() throws {
        // A closure: passing flowModuleV0 itself would define flow_module_v0 again in the tests.
        host = try TestHost(entry: { FlowModuleSDK.entry(Anime4KModule.self, host: $0, module: $1, error: $2) }, resources: TestResources.directory())
        try host.activate()
    }

    func node(_ id: String) throws -> TestDisplayNode {
        try #require(host.displayNodes.first { $0.id == Self.prefix + id })
    }

    func spec(_ width: Int, _ height: Int) -> NodeSpec {
        NodeSpec(size: PixelSize(width: width, height: height), pixelFormat: .rgba16Float)
    }

    @Test func registersModeAShaderByShader() {
        let ids = ["Clamp_Highlights.main", "Clamp_Highlights.pre-kernel"] + Self.modeA.dropFirst()
        #expect(host.displayNodes.map(\.id) == ids.map { Self.prefix + $0 })
    }

    @Test func descriptorsFollowTheDirectives() throws {
        let statistics = Self.prefix + "Clamp_Highlights.STATSMAX"
        #expect(try node("Clamp_Highlights.main").descriptor == NodeDescriptor(
            id: Self.prefix + "Clamp_Highlights.main", hook: .main, savedTexture: statistics
        ))
        #expect(try node("Clamp_Highlights.pre-kernel").descriptor == NodeDescriptor(
            id: Self.prefix + "Clamp_Highlights.pre-kernel", hook: .preKernel, bindings: [statistics]
        ))
        #expect(try node("Upscale_CNN_x2_M").descriptor == NodeDescriptor(id: Self.prefix + "Upscale_CNN_x2_M", hook: .main))
        // NATIVE only for //!WHEN.
        #expect(try node("AutoDownscalePre_x2").descriptor == NodeDescriptor(
            id: Self.prefix + "AutoDownscalePre_x2", hook: .main, bindings: ["NATIVE"]
        ))
    }

    @Test func upscalesTwiceAboveOnePointTwo() throws {
        let upscale = try node("Upscale_CNN_x2_VL")
        let at2x = NodeContext(hook: .main, scaledSize: PixelSize(width: 768, height: 432))
        let textures = try upscale.configure(input: spec(384, 216), context: at2x)
        #expect(textures.output == spec(768, 432))
        #expect(textures.scratch.allSatisfy { $0 == ScratchTexture(size: PixelSize(width: 384, height: 216), format: .rgba16Float) })
        let at1x = NodeContext(hook: .main, scaledSize: PixelSize(width: 384, height: 216))
        #expect(throws: ModuleError(.failed, "//!WHEN is false")) { try upscale.configure(input: spec(384, 216), context: at1x) }
    }

    @Test func downscalesBeforeTheLastUpscale() throws {
        let native = ["NATIVE": spec(384, 216)]
        let x2 = try node("AutoDownscalePre_x2")
        let x4 = try node("AutoDownscalePre_x4")
        let at1point5 = NodeContext(hook: .main, scaledSize: PixelSize(width: 576, height: 324), bindings: native)
        #expect(try x2.configure(input: spec(768, 432), context: at1point5) == NodeTextures(output: spec(576, 324)))
        #expect(throws: ModuleError.self) { try x4.configure(input: spec(768, 432), context: at1point5) }
        let at3x = NodeContext(hook: .main, scaledSize: PixelSize(width: 1152, height: 648), bindings: native)
        #expect(try x4.configure(input: spec(768, 432), context: at3x) == NodeTextures(output: spec(576, 324)))
        #expect(throws: ModuleError.self) { try x2.configure(input: spec(768, 432), context: at3x) }
    }

    /// Single-channel statistics, as mpv's `//!COMPONENTS 1`, saved for `pre-kernel` in a four-channel output.
    @Test func clampKeepsItsStatisticsForPreKernel() throws {
        let context = NodeContext(hook: .main, scaledSize: PixelSize(width: 768, height: 432))
        #expect(try node("Clamp_Highlights.main").configure(input: spec(384, 216), context: context) == NodeTextures(
            output: spec(384, 216), scratch: [ScratchTexture(size: PixelSize(width: 384, height: 216), format: .r16Float)]
        ))
    }

    /// A scratch texture is reused once no later pass reads it: Restore_CNN_UL saves 24 textures, at most 15 at once.
    @Test func scratchTexturesAreReused() throws {
        let shader = try #require(Anime4KShader.named("Anime4K_Restore_CNN_UL"))
        let node = Anime4KShaderNode(shader: shader, hook: .main, library: ShaderLibrary { try TestResources.directory() })
        let textures = try node.configure(input: spec(384, 216), context: NodeContext(hook: .main, scaledSize: PixelSize(width: 384, height: 216)))
        #expect(shader.passes.count - 1 == 24)
        #expect(textures.scratch.count == 15)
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

    /// The Render thread's rule, at an output size each node runs at.
    @Test(.enabled(if: TestDisplayNode.supportsMetal4)) func encodeDoesNotAllocate() throws {
        let runner = try ShaderRunner()
        let input = try runner.texture(Picture(width: 64, height: 32, pixels: [Float](repeating: 0.5, count: 64 * 32 * 4)))
        let source = spec(64, 32)
        for node in host.displayNodes {
            let bindings = Dictionary(uniqueKeysWithValues: node.descriptor.bindings.map { ($0, source) })
            let textures = [2.0, 1.5, 3].lazy.compactMap { scale in
                try? node.configure(input: source, context: NodeContext(
                    hook: node.descriptor.hook, scaledSize: PixelSize(width: Int(64 * scale), height: Int(32 * scale)), bindings: bindings
                ))
            }.first
            let allocations = try node.encodeAllocations(
                input: Metal4NodeTexture(texture: input),
                textures: #require(textures, "\(node.id) runs at no size"),
                bindings: node.descriptor.bindings.map { _ in Metal4NodeTexture(texture: input) }
            )
            #expect(allocations == 0, "\(node.id)")
        }
    }
}
