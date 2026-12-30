@testable import K7Anime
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

    @Test func hasOneTypeWithAVariant() {
        #expect(module.host.nodeTypes.map(\.id) == ["\(ActiveModule.id).upscale"])
        #expect(module.host.displayNodes.isEmpty)
        #expect(module.type.title == "k7 Anime")
        #expect(module.type.graph == .display)
        #expect(module.type.parameters == [
            NodeParameter(name: "variant", title: "Variant", kind: .choice(["Standard", "DT"]), defaultValue: .string("Standard")),
        ])
    }

    @Test func makesTheShaderOfTheVariant() throws {
        #expect(K7AnimeShader.all.map(\.variant) == ["Standard", "DT"])
        for shader in K7AnimeShader.all {
            let node = try module.node(shader)
            #expect(node.id == "\(ActiveModule.id).\(shader.variant)")
            #expect(node.descriptor.hook == .main)
        }
        #expect(try module.type.make().map(\.id) == ["\(ActiveModule.id).Standard"])
    }

    // MARK: Sizes

    /// `//!WHEN`: both axes over 1.2.
    @Test(arguments: [
        (scaled: (100, 50), runs: false), ((120, 60), false), ((121, 60), false), ((120, 61), false), ((121, 61), true), ((400, 200), true),
    ]) func runsWhereMPVDoes(scaled: (Int, Int), runs: Bool) throws {
        for shader in K7AnimeShader.all {
            let textures = try? module.node(shader).configure(PixelSize(width: 100, height: 50), scaledSize: PixelSize(width: scaled.0, height: scaled.1))
            let output = NodeSpec(size: PixelSize(width: 200, height: 100), pixelFormat: .rgba16Float)
            #expect(textures?.output == (runs ? output : nil), "\(shader.variant)")
        }
    }

    @Test func leavesOutWhatMetalHasNoTextureFor() throws {
        let node = try module.node(K7AnimeShader.all[0])
        for (width, runs) in [(8192, true), (8193, false)] {
            #expect(node.runs(PixelSize(width: width, height: 100), scaledSize: PixelSize(width: 20000, height: 200)) == runs, "\(width)")
        }
    }

    /// `render` fails for a pixel left unwritten.
    @Test(.requiresMetal4, arguments: [(1, 1), (2, 1), (1, 3), (41, 23), (33, 17)]) func writesEveryPixel(width: Int, height: Int) throws {
        for shader in K7AnimeShader.all {
            let output = try module.node(shader).render(
                TestImage(width: width, height: height, fill: SIMD4(repeating: 0.5)), scaledSize: PixelSize(width: 2 * width, height: 2 * height)
            )
            #expect(output.size == PixelSize(width: 2 * width, height: 2 * height), "\(shader.variant)")
            // The networks ignore alpha, which stays.
            #expect(output.pixels.allSatisfy { $0.w == 0.5 }, "\(shader.variant)")
        }
    }

    @Test(.requiresMetal4, arguments: K7AnimeShader.all) func bandsChangeNothing(_ shader: K7AnimeShader) throws {
        try expectSameInBands(margin: #require(shader.dispatches[0].margin), shader.variant) { picture, bandCount in
            try bandedNode(shader, bandCount: bandCount).render(
                picture, scaledSize: PixelSize(width: 2 * picture.width, height: 2 * picture.height)
            )
        }
    }

    private func bandedNode(_ shader: K7AnimeShader, bandCount: Int) throws -> TestDisplayNode {
        let host = try BandedModule.$bandCount.withValue(bandCount) {
            let host = try TestHost(BandedModule.self, resources: Bundle.module.resourceURL)
            try host.activate()
            return host
        }
        return try #require(host.displayNode(shader.variant))
    }

    // MARK: Half precision

    /// A ramp over flat patches of some levels of 10 bits: in 0–1, and each patch flat and near its level.
    @Test(.requiresMetal4, arguments: K7AnimeShader.all) func flatAreasStayFlatAndFinite(_ shader: K7AnimeShader) throws {
        let levels = [0, 1, 4, 64, 100, 300, 512, 700, 940, 1019, 1022, 1023].map { Float($0) / 1023 }
        let patch = 48
        let size = PixelSize(width: levels.count * patch, height: 2 * patch)
        let pixels = (0..<size.height * size.width).map { index in
            let x = index % size.width
            let value = index < patch * size.width ? levels[x / patch] : Float(x) / Float(size.width - 1)
            return SIMD4(value, value, value, 1)
        }
        let output = PixelSize(width: 2 * size.width, height: 2 * size.height)
        let picture = try module.node(shader).render(TestImage(width: size.width, height: size.height, pixels: pixels), scaledSize: output)
        var worst: Float = 0
        for (index, level) in levels.enumerated() {
            // The middle, which the convolutions do not reach from other patches.
            let start = (x: index * 2 * patch + 32, y: 32)
            for y in start.y..<start.y + 32 {
                for x in start.x..<start.x + 32 {
                    let pixel = picture.pixels[y * output.width + x]
                    // Only the four pixels of a source pixel may differ.
                    let first = picture.pixels[(start.y + y % 2) * output.width + start.x + x % 2]
                    for channel in 0..<3 {
                        #expect(abs(pixel[channel] - first[channel]) * 255 < 0.1, "\(level) at \(x), \(y)")
                        worst = max(worst, abs(pixel[channel] - level) * 255)
                    }
                }
            }
        }
        print("\(shader.variant): flat areas at most \(worst)/255 off")
        #expect(picture.pixels.allSatisfy { pixel in (0..<3).allSatisfy { (0...1).contains(pixel[$0]) } })
        // The networks themselves, in 32 bits: 0.60 and 1.41 for DT; here 0.67 and 1.49.
        #expect(worst < 1.6)
    }

    // MARK: Encoding

    @Test func theLibraryHasTheCatalogsKernels() throws {
        #expect(try Set(library().functionNames) == Set(K7AnimeShader.all.flatMap(\.dispatches).map(\.function)))
    }

    private func library() throws -> any MTLLibrary {
        let url = try #require(Bundle.module.url(forResource: "K7Anime", withExtension: "metallib"))
        return try #require(MTLCreateSystemDefaultDevice()).makeLibrary(URL: url)
    }

    @Test(.requiresMetal4) func dispatchesFitTheirKernels() throws {
        let library = try library()
        for shader in K7AnimeShader.all {
            let kernels = shader.dispatches.map { dispatch in
                ExpectedKernel(function: dispatch.function, scratch: dispatch.textures.map { if case .scratch(let index) = $0 { index } else { nil } })
            }
            try expectKernelsFit(kernels, scratchCount: shader.scratchCount, library: library, shader.variant)
        }
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer, arguments: K7AnimeShader.all) func encodeDoesNotAllocate(_ shader: K7AnimeShader) throws {
        // Not in more: past some 60 dispatches Metal grows the command buffer, which Flow reuses and this does not.
        for bandCount in [1, 3] {
            let allocations = try bandedNode(shader, bandCount: bandCount).encodeAllocations(
                TestImage(width: 40, height: 160), scaledSize: PixelSize(width: 80, height: 320)
            )
            #expect(allocations == 0, "\(bandCount) bands")
        }
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        try await expectReleasesEverything(K7AnimeModule.self, type: "upscale", resources: Bundle.module.resourceURL)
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
        for shader in K7AnimeShader.all { try components.register(DoublingNode(shader: shader, host: host, bandCount: Self.bandCount)) }
    }
}
