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
            NodeParameter(name: "quality", title: "Quality", kind: .choice(["HQ", "Fast"]), defaultValue: .string("Fast")),
            NodeParameter(name: "variant", title: "Variant", kind: .choice(["Neutral", "Denoise + Sharpen", "Denoise + Soften"]), defaultValue: .string("Neutral")),
        ])
    }

    @Test func makesTheShaderOfTheArguments() throws {
        let expected = [
            "Fast Neutral": "C4F16", "Fast Denoise + Sharpen": "C4F16_DS", "Fast Denoise + Soften": "C4F16_DN",
            "HQ Neutral": "C4F32", "HQ Denoise + Sharpen": "C4F32_DS", "HQ Denoise + Soften": "C4F32_DN",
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
            let textures = try? module.node(shader).configure(PixelSize(width: 100, height: 50), scaledSize: PixelSize(width: scaled.0, height: scaled.1))
            let output = NodeSpec(size: PixelSize(width: 200, height: 100), pixelFormat: .r16Float)
            #expect(textures?.output == (runs ? output : nil), "\(shader.name)")
        }
    }

    @Test func leavesOutWhatMetalHasNoTextureFor() throws {
        let node = try module.node(ArtCNNShader.all[0])
        for (width, runs) in [(8192, true), (8193, false)] {
            let textures = try? node.configure(PixelSize(width: width, height: 100), scaledSize: PixelSize(width: 20000, height: 200))
            #expect((textures != nil) == runs, "\(width)")
        }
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

    @Test(.requiresMetal4, arguments: ArtCNNShader.all) func bandsChangeNothing(_ shader: ArtCNNShader) throws {
        try expectSameInBands(margin: #require(shader.dispatches[0].margin), shader.name) { picture, bandCount in
            try bandedNode(shader, bandCount: bandCount).render(
                picture, scaledSize: PixelSize(width: 2 * picture.width, height: 2 * picture.height)
            )
        }
    }

    /// The luma is a decoded plane, whose size a stream may change before Flow makes a new plan. The picture may be wrong
    /// then, but nothing may trap or loop.
    @Test(.requiresMetal4, .timeLimit(.minutes(1)), arguments: [(4, 1), (10, 1), (300, 1), (300, 8)])
    func encodesFramesOfAnotherSize(planned: Int, bandCount: Int) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let node = try bandedNode(ArtCNNShader.all[0], bandCount: bandCount)
        let textures = try node.configure(PixelSize(width: 64, height: planned), scaledSize: PixelSize(width: 128, height: 2 * planned))
        for (width, height) in [(64, 1), (64, planned - 1), (32, planned / 2), (64, planned + 1), (128, 2 * planned), (64, 16384)] {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Unorm, width: width, height: height, mipmapped: false)
            let frame = try #require(device.makeTexture(descriptor: descriptor))
            _ = try node.run(input: Metal4NodeTexture(texture: frame), textures: textures)
        }
    }

    private func bandedNode(_ shader: ArtCNNShader, bandCount: Int) throws -> TestDisplayNode {
        let host = try BandedModule.$bandCount.withValue(bandCount) {
            let host = try TestHost(BandedModule.self, resources: Bundle.module.resourceURL)
            try host.activate()
            return host
        }
        return try #require(host.displayNode(shader.name))
    }

    // MARK: Half precision

    /// A ramp of 10 bits over flat patches of some of its levels: finite, and each patch flat and near its level.
    @Test(.requiresMetal4, arguments: ArtCNNShader.all) func flatAreasStayFlatAndFinite(_ shader: ArtCNNShader) throws {
        let levels = [0, 1, 4, 64, 100, 300, 512, 700, 940, 1019, 1022, 1023]
        let patch = 48
        let size = PixelSize(width: levels.count * patch, height: 2 * patch)
        let luma = TestImage(luma: (0..<size.height * size.width).map { index in
            let x = index % size.width
            return index < patch * size.width ? levels[x / patch] : 1023 * x / (size.width - 1)
        }, size: size, bitDepth: 10)
        let output = PixelSize(width: 2 * size.width, height: 2 * size.height)
        let picture = try module.node(shader).render(luma, scaledSize: output)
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
                    worst = max(worst, abs(value - Float(level) / 1023) * 255)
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
        // Not in more: past some 60 dispatches Metal grows the command buffer, which Flow reuses and this does not.
        for bandCount in [1, 3] {
            let allocations = try bandedNode(shader, bandCount: bandCount).encodeAllocations(
                TestImage(width: 40, height: 160), scaledSize: PixelSize(width: 80, height: 320)
            )
            #expect(allocations == 0, "\(bandCount) bands")
        }
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        try await expectReleasesEverything(ArtCNNModule.self, type: "upscale", resources: Bundle.module.resourceURL)
    }
}

/// The shaders' nodes, in `bandCount` bands.
private final class BandedModule: FlowModule {
    @TaskLocal static var bandCount = 1

    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        for shader in ArtCNNShader.all { try components.register(DoublingNode(shader: shader, host: host, bandCount: Self.bandCount)) }
    }
}
