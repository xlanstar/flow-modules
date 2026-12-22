@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

@MainActor
struct ModuleTests {
    let module: ActiveModule

    init() throws {
        module = try ActiveModule()
    }

    // MARK: Parameters

    @Test func hasOneTypeWithAModeAndAQuality() {
        #expect(module.host.nodeTypes.map(\.id) == ["\(ActiveModule.id).mode"])
        #expect(module.host.displayNodes.isEmpty)
        #expect(module.type.title == "Anime4K")
        #expect(module.type.graph == .display)
        #expect(module.type.parameters == [
            NodeParameter(name: "mode", title: "Mode", kind: .choice(["A", "B", "C", "A+A", "B+B", "C+A"]), defaultValue: .string("A")),
            NodeParameter(name: "quality", title: "Quality", kind: .choice(["HQ", "Fast"]), defaultValue: .string("HQ")),
        ])
    }

    @Test func makesTheModesShadersInOrder() throws {
        let clamp = ["Clamp_Highlights", "Clamp_Highlights.pre-kernel"]
        let downscalers = ["AutoDownscalePre_x2", "AutoDownscalePre_x4"]
        let expected = [
            "A HQ": ["Restore_CNN_VL", "Upscale_CNN_x2_VL"] + downscalers + ["Upscale_CNN_x2_M"],
            "B HQ": ["Restore_CNN_Soft_VL", "Upscale_CNN_x2_VL"] + downscalers + ["Upscale_CNN_x2_M"],
            "C HQ": ["Upscale_Denoise_CNN_x2_VL"] + downscalers + ["Upscale_CNN_x2_M"],
            "A+A HQ": ["Restore_CNN_VL", "Upscale_CNN_x2_VL"] + downscalers + ["Restore_CNN_M", "Upscale_CNN_x2_M"],
            "B+B HQ": ["Restore_CNN_Soft_VL", "Upscale_CNN_x2_VL"] + downscalers + ["Restore_CNN_Soft_M", "Upscale_CNN_x2_M"],
            "C+A HQ": ["Upscale_Denoise_CNN_x2_VL"] + downscalers + ["Restore_CNN_M", "Upscale_CNN_x2_M"],
            "A Fast": ["Restore_CNN_M", "Upscale_CNN_x2_M"] + downscalers + ["Upscale_CNN_x2_S"],
            "B Fast": ["Restore_CNN_Soft_M", "Upscale_CNN_x2_M"] + downscalers + ["Upscale_CNN_x2_S"],
            "C Fast": ["Upscale_Denoise_CNN_x2_M"] + downscalers + ["Upscale_CNN_x2_S"],
            "A+A Fast": ["Restore_CNN_M", "Upscale_CNN_x2_M"] + downscalers + ["Restore_CNN_S", "Upscale_CNN_x2_S"],
            "B+B Fast": ["Restore_CNN_Soft_M", "Upscale_CNN_x2_M"] + downscalers + ["Restore_CNN_Soft_S", "Upscale_CNN_x2_S"],
            "C+A Fast": ["Upscale_Denoise_CNN_x2_M"] + downscalers + ["Restore_CNN_S", "Upscale_CNN_x2_S"],
        ]
        for (mode, shaders) in expected {
            let arguments = mode.split(separator: " ").map(String.init)
            #expect(try module.nodes(arguments[0], arguments[1]).map(\.id) == (clamp + shaders).map { "\(ActiveModule.id).\($0)" }, "\(mode)")
        }
        #expect(try module.type.make().map(\.id) == module.nodes("A", "HQ").map(\.id))
    }

    // MARK: Sizes

    /// 1x runs what restores, 1.2 is not over 1.2, 1.5x and 3x need a downscaler before the last upscaler.
    @Test(.enabled(if: TestDisplayNode.supportsMetal4), arguments: [
        (scale: 1.0, picture: 1.0, skipped: ["Upscale_CNN_x2_M", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (1.2, 1, ["Upscale_CNN_x2_M", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (1.5, 1.5, ["AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (2, 2, ["AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (3, 3, ["AutoDownscalePre_x2"]),
        (4, 4, ["AutoDownscalePre_x2", "AutoDownscalePre_x4"]),
    ]) func leavesOutWhatTheSizeDoesNotNeed(scale: Double, picture: Double, skipped: [String]) throws {
        func size(_ scale: Double) -> PixelSize { PixelSize(width: Int(40 * scale), height: Int(20 * scale)) }
        let result = try NodeGraph(entries: [module.nodes("A", "Fast")]).render(TestImage(width: 40, height: 20), output: size(scale))
        #expect(result.picture.size == size(picture))
        #expect(result.skipped == skipped.map { "\(ActiveModule.id).\($0)" })
    }

    /// Both axes must need it, and odd sizes round as mpv's.
    @Test func sizesAreOfBothAxes() throws {
        let nodes = try module.nodesByShader()
        let image = TestImage(width: 40, height: 20)
        let upscaler = try #require(nodes["Upscale_CNN_x2_S"]?.first)
        #expect(!upscaler.runs(image, scaledSize: PixelSize(width: 80, height: 20)))
        let downscaler = try #require(nodes["AutoDownscalePre_x4"]?.first)
        let output = try downscaler.configure(image, scaledSize: PixelSize(width: 121, height: 61), bindings: ["STATSMAX": image]).output
        #expect(output.size == PixelSize(width: 61, height: 31))
    }

    // MARK: Instances

    /// The second entry's Clamp_Highlights leaves the first's picture as it is but for rounding, unless either reads the
    /// other's STATSMAX.
    @Test(.enabled(if: TestDisplayNode.supportsMetal4)) func entriesKeepTheirSavedTexturesApart() throws {
        let checkerboard = (0..<40 * 20).map { SIMD4<Float>(repeating: ($0 % 40 / 4 + $0 / 40 / 4).isMultiple(of: 2) ? 0.9 : 0.1) }
        let source = TestImage(width: 40, height: 20, pixels: checkerboard)
        let first = try module.nodes("A", "Fast")
        let second = try module.nodes("C", "HQ")
        func picture(_ entries: [[TestDisplayNode]]) throws -> TestImage {
            try NodeGraph(entries: entries).render(source, output: PixelSize(width: 80, height: 40)).picture
        }
        let alone = try picture([first])
        func difference(_ entries: [[TestDisplayNode]]) throws -> Float {
            try zip(picture(entries).pixels, alone.pixels).map { abs(($0 - $1).x) }.max() ?? 0
        }
        #expect(try difference([first, second]) < 0.001)
        // In one entry, the later STATSMAX hides the earlier.
        #expect(try difference([first + second]) > 0.01)
    }

    /// So Flow never looks outside the entry (docs/architecture/rendering.md#紋理表).
    @Test func modesSaveWhatTheyBind() throws {
        for mode in Anime4KMode.official {
            var saved: Set<String> = []
            for node in try module.nodes(mode.name, mode.quality) {
                #expect(saved.isSuperset(of: node.descriptor.bindings), "\(mode): \(node.id)")
                if let name = node.descriptor.savedTexture { saved.insert(name) }
            }
        }
    }

    // MARK: Encoding

    /// Each kernel has the textures its dispatch binds and reads only scratch textures written before; and some dispatch
    /// needs all of them, so fewer would not do.
    @Test func dispatchesFitTheirKernels() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let library = try device.makeLibrary(URL: #require(Bundle.module.url(forResource: "Anime4K", withExtension: "metallib")))
        #expect(Set(library.functionNames) == Set(Anime4KShader.all.flatMap(\.dispatches).map(\.function)))
        for shader in Anime4KShader.all {
            var steps: [(reads: Set<Int>, writes: Set<Int>)] = []
            for dispatch in shader.dispatches {
                var reflection: MTLComputePipelineReflection?
                _ = try device.makeComputePipelineState(
                    function: #require(library.makeFunction(name: dispatch.function)), options: .bindingInfo, reflection: &reflection
                )
                let bindings = try #require(reflection).bindings.sorted { $0.index < $1.index }
                #expect(bindings.map(\.index) == Array(dispatch.textures.indices), "\(dispatch.function)")
                var step = (reads: Set<Int>(), writes: Set<Int>())
                for (binding, texture) in zip(bindings, dispatch.textures) {
                    guard case .scratch(let index) = texture else { continue }
                    if binding.access != .writeOnly { step.reads.insert(index) }
                    if binding.access != .readOnly { step.writes.insert(index) }
                }
                let written = steps.reduce(into: Set<Int>()) { $0.formUnion($1.writes) }
                #expect(written.isSuperset(of: step.reads), "\(dispatch.function)")
                steps.append(step)
            }
            var needed: Set<Int> = []
            var peak = 0
            for step in steps.reversed() {
                peak = max(peak, needed.union(step.reads).union(step.writes).count)
                needed = needed.subtracting(step.writes).union(step.reads)
            }
            #expect(peak == shader.scratch.count, "\(shader.id)")
        }
    }

    @Test(.enabled(if: TestDisplayNode.supportsMetal4)) func encodeDoesNotAllocate() throws {
        let image = TestImage(width: 40, height: 20)
        for node in try module.nodesByShader().values.joined() {
            let bindings = Dictionary(uniqueKeysWithValues: node.descriptor.bindings.map { ($0, image) })
            let size = try #require([1.5, 3].map { PixelSize(width: Int(40 * $0), height: Int(20 * $0)) }.first {
                node.runs(image, scaledSize: $0, bindings: bindings)
            }, "\(node.id) runs at no size")
            let allocations = try node.encodeAllocations(image, scaledSize: size, bindings: bindings)
            #expect(allocations == 0, "\(node.id)")
        }
    }

    @Test(.enabled(if: TestDisplayNode.supportsMetal4), .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        let host = try TestHost(Anime4KModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        let device = try #require(MTLCreateSystemDefaultDevice())
        for node in try #require(host.nodeType("mode")).make() {
            try node.prepare(device: device)
        }
        host.retire()
        while !host.isDestroyed {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(host.liveReferences == 0)
    }

    @Test func needsItsMetalLibrary() throws {
        let host = try TestHost(Anime4KModule.self)
        try host.activate()
        let node = try #require(host.nodeType("mode")?.make().first)
        #expect(throws: ModuleError.self) { try node.prepare(device: #require(MTLCreateSystemDefaultDevice())) }
    }
}
