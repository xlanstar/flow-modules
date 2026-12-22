@testable import ArtCNN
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

    @Test func hasOneTypeWithAQualityAndAVariant() {
        #expect(module.host.nodeTypes.map(\.id) == ["\(ActiveModule.id).upscale"])
        #expect(module.host.displayNodes.isEmpty)
        #expect(module.type.title == "ArtCNN")
        #expect(module.type.graph == .display)
        #expect(module.type.parameters == [
            NodeParameter(name: "quality", title: "Quality", kind: .choice(["Fast", "HQ"]), defaultValue: .string("Fast")),
            NodeParameter(name: "variant", title: "Variant", kind: .choice(["Neutral", "Sharp", "Soft"]), defaultValue: .string("Neutral")),
        ])
    }

    @Test func makesTheShaderOfTheArguments() throws {
        let expected = [
            "Fast Neutral": "C4F16", "Fast Sharp": "C4F16_DS", "Fast Soft": "C4F16_DN",
            "HQ Neutral": "C4F32", "HQ Sharp": "C4F32_DS", "HQ Soft": "C4F32_DN",
        ]
        #expect(ArtCNNShader.all.count == expected.count)
        for shader in ArtCNNShader.all {
            let name = try #require(expected["\(shader.quality) \(shader.variant)"])
            let node = try module.node(shader)
            #expect(node.id == "\(ActiveModule.id).\(name)")
            #expect(node.descriptor.hook == .plane(.luma))
        }
        #expect(try module.type.make().map(\.id) == ["\(ActiveModule.id).C4F16"])
    }

    // MARK: Sizes

    /// `//!WHEN`: both axes over 1.3.
    @Test(arguments: [
        (scaled: (100, 50), runs: false), ((130, 65), false), ((131, 65), false), ((130, 66), false), ((131, 66), true), ((400, 200), true),
    ]) func runsWhereMPVDoes(scaled: (Int, Int), runs: Bool) throws {
        for shader in ArtCNNShader.all {
            let textures = try? configure(module.node(shader), PixelSize(width: 100, height: 50), scaled: PixelSize(width: scaled.0, height: scaled.1))
            let output = NodeSpec(size: PixelSize(width: 200, height: 100), pixelFormat: .r16Float)
            #expect(textures?.output == (runs ? output : nil), "\(shader.name)")
        }
    }

    @Test func leavesOutWhatMetalHasNoTextureFor() throws {
        let node = try module.node(ArtCNNShader.all[0])
        for (width, runs) in [(8192, true), (8193, false)] {
            let textures = try? configure(node, PixelSize(width: width, height: 100), scaled: PixelSize(width: 20000, height: 200))
            #expect((textures != nil) == runs, "\(width)")
        }
    }

    private func configure(_ node: TestDisplayNode, _ size: PixelSize, scaled: PixelSize) throws -> NodeTextures {
        try node.configure(
            input: NodeSpec(size: size, pixelFormat: .r16Float), context: NodeContext(hook: node.descriptor.hook, sourceSize: size, scaledSize: scaled)
        )
    }

    /// `render` fails for a pixel left unwritten.
    @Test(.requiresMetal4, arguments: [(1, 1), (2, 1), (1, 3), (41, 23), (33, 17)]) func writesEveryPixel(width: Int, height: Int) throws {
        for shader in ArtCNNShader.all {
            let output = try module.node(shader).render(
                TestImage(width: width, height: height, fill: SIMD4(repeating: 0.5)), scaledSize: PixelSize(width: 2 * width, height: 2 * height)
            )
            #expect(output.size == PixelSize(width: 2 * width, height: 2 * height), "\(shader.name)")
        }
    }

    // MARK: Half precision

    /// A ramp of 10 bits over flat patches of some of its levels: finite, and each patch flat and near its level.
    @Test(.requiresMetal4, arguments: ArtCNNShader.all) func flatAreasStayFlatAndFinite(_ shader: ArtCNNShader) throws {
        let levels: [UInt16] = [0, 1, 4, 64, 100, 300, 512, 700, 940, 1019, 1022, 1023]
        let patch = 48
        let size = PixelSize(width: levels.count * patch, height: 2 * patch)
        let luma = LumaPlane(size: size, bits: 10, samples: (0..<size.height * size.width).map { index in
            let x = index % size.width
            return index < patch * size.width ? levels[x / patch] : UInt16(1023 * x / (size.width - 1))
        })
        let output = PixelSize(width: 2 * size.width, height: 2 * size.height)
        let picture = try luma.render(module.node(shader), scaledSize: output)
        #expect(picture.pixels.allSatisfy { (0...1).contains($0.x) })
        var worst: Float = 0
        for (index, level) in levels.enumerated() {
            // The middle, which the convolutions do not reach from other patches.
            let start = (x: index * 2 * patch + 32, y: 32)
            for y in start.y..<start.y + 32 {
                for x in start.x..<start.x + 32 {
                    let value = picture.pixels[y * output.width + x].x
                    // Only the four pixels of a source pixel may differ.
                    let first = picture.pixels[(start.y + y % 2) * output.width + start.x + x % 2].x
                    #expect(abs(value - first) * 255 < 0.1, "\(level) at \(x), \(y)")
                    worst = max(worst, abs(value - luma.value(level)) * 255)
                }
            }
        }
        print("\(shader.name): flat areas at most \(worst)/255 off")
        // At most 0.39.
        #expect(worst < 0.5)
    }

    // MARK: Encoding

    @Test func theLibraryHasTheCatalogsKernels() throws {
        #expect(try Set(library().functionNames) == Set(ArtCNNShader.all.flatMap(\.dispatches).map(\.function)))
    }

    private func library() throws -> any MTLLibrary {
        let url = try #require(Bundle.module.url(forResource: "ArtCNN", withExtension: "metallib"))
        return try #require(MTLCreateSystemDefaultDevice()).makeLibrary(URL: url)
    }

    @Test(.requiresMetal4) func dispatchesFitTheirKernels() throws {
        let library = try library()
        for shader in ArtCNNShader.all {
            let kernels = shader.dispatches.map { dispatch in
                ExpectedKernel(function: dispatch.function, scratch: dispatch.textures.map { if case .scratch(let index) = $0 { index } else { nil } })
            }
            try expectKernelsFit(kernels, scratchCount: shader.scratchCount, library: library, shader.name)
        }
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer, arguments: ArtCNNShader.all) func encodeDoesNotAllocate(_ shader: ArtCNNShader) throws {
        let allocations = try module.node(shader).encodeAllocations(TestImage(width: 40, height: 20), scaledSize: PixelSize(width: 80, height: 40))
        #expect(allocations == 0)
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        try await expectReleasesEverything(ArtCNNModule.self, type: "upscale", resources: Bundle.module.resourceURL)
    }

    @Test func needsItsMetalLibrary() throws {
        let host = try TestHost(ArtCNNModule.self)
        try host.activate()
        let node = try #require(host.nodeType("upscale")?.make().first)
        #expect(throws: ModuleError.self) { try node.prepare(device: #require(MTLCreateSystemDefaultDevice())) }
    }
}
