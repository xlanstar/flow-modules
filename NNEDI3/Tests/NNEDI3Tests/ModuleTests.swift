@testable import NNEDI3
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

@MainActor
struct ModuleTests {
    /// Between halves just below 1; the GPU rounds down to one when it writes a texture.
    static let halfStep: Float = 1 / 2048

    let module: ActiveModule

    init() throws {
        module = try ActiveModule()
    }

    // MARK: Parameters

    @Test func hasOneTypeWithNeuronsAndAWindow() {
        #expect(module.host.nodeTypes.map(\.id) == ["\(ActiveModule.id).upscale"])
        #expect(module.host.displayNodes.isEmpty)
        #expect(module.type.title == "NNEDI3")
        #expect(module.type.graph == .display)
        #expect(module.type.parameters == [
            NodeParameter(name: "neurons", title: "Neurons", kind: .choice(["16", "32", "64", "128", "256"]), defaultValue: .string("32")),
            NodeParameter(name: "window", title: "Window", kind: .choice(["8x4", "8x6"]), defaultValue: .string("8x4")),
        ])
    }

    @Test func makesTheNetworkOfTheArguments() throws {
        #expect(NNEDI3Network.all.count == 10)
        for network in NNEDI3Network.all {
            let node = try module.node(network)
            #expect(node.id == "\(ActiveModule.id).\(network.neurons)_\(network.window)")
            #expect(node.descriptor.hook == .plane(.luma))
        }
        #expect(try module.type.make().map(\.id) == ["\(ActiveModule.id).32_8x4"])
    }

    // MARK: Sizes

    /// `//!WHEN` and `//!OFFSET` of each side: over 1 / 0.707106 times as wide or high, which is 1414.215 for 1000.
    @Test(arguments: [
        (scaled: (1000, 1000), doubled: (false, false)), ((1414, 1414), (false, false)), ((1415, 1414), (true, false)),
        ((1414, 1415), (false, true)), ((1415, 1415), (true, true)), ((4000, 4000), (true, true)), ((500, 2000), (false, true)),
    ]) func doublesTheSidesMPVDoes(scaled: (Int, Int), doubled: (width: Bool, height: Bool)) throws {
        let node = try module.node(NNEDI3Network.all[0])
        let textures = try? node.configure(PixelSize(width: 1000, height: 1000), scaledSize: PixelSize(width: scaled.0, height: scaled.1))
        guard doubled.width || doubled.height else {
            #expect(textures == nil)
            return
        }
        let output = try #require(textures?.output)
        #expect(output.size == PixelSize(width: doubled.width ? 2000 : 1000, height: doubled.height ? 2000 : 1000))
        #expect(output.pixelFormat == .r16Float)
        #expect(output.offset == SIMD2(doubled.width ? 0.5 / 2000 : 0, doubled.height ? 0.5 / 2000 : 0))
        #expect(textures?.scratch.count == (doubled.width && doubled.height ? 1 : 0))
    }

    /// What an earlier node moved stays moved.
    @Test func addsToTheInputsOffset() throws {
        let node = try module.node(NNEDI3Network.all[0])
        let input = NodeSpec(size: PixelSize(width: 100, height: 50), pixelFormat: .r16Float, offset: SIMD2(0.25, -0.125))
        let context = NodeContext(hook: .plane(.luma), nativeSize: input.size, scaledSize: PixelSize(width: 200, height: 100))
        #expect(try node.configure(input: input, context: context).output.offset == SIMD2(0.25 + 0.0025, -0.125 + 0.005))
    }

    @Test func leavesOutWhatMetalHasNoTextureFor() throws {
        let node = try module.node(NNEDI3Network.all[0])
        for (width, runs) in [(8192, true), (8193, false)] {
            let textures = try? node.configure(PixelSize(width: width, height: 100), scaledSize: PixelSize(width: 20000, height: 200))
            #expect((textures != nil) == runs, "\(width)")
        }
    }

    /// `render` fails for a pixel left unwritten.
    @Test(.requiresMetal4, arguments: [(1, 1), (2, 1), (1, 3), (41, 23), (33, 17)]) func writesEveryPixel(width: Int, height: Int) throws {
        for network in NNEDI3Network.all {
            for (x, y) in [(2, 2), (2, 1), (1, 2)] {
                let output = PixelSize(width: x * width, height: y * height)
                let picture = try module.node(network).render(TestImage(width: width, height: height, fill: SIMD4(repeating: 0.5)), scaledSize: output)
                #expect(picture.size == output, "\(network.name)")
            }
        }
    }

    /// The picture's own samples are where they were, in the even columns and rows.
    @Test(.requiresMetal4, arguments: [(2, 2), (2, 1), (1, 2)]) func keepsThePicturesSamples(x: Int, y: Int) throws {
        let size = PixelSize(width: 40, height: 30)
        let samples = (0..<size.width * size.height).map { _ in Int.random(in: 0...1023) }
        let picture = try module.node(NNEDI3Network.all[0]).render(
            TestImage(luma: samples, size: size, bitDepth: 10), scaledSize: PixelSize(width: x * size.width, height: y * size.height)
        )
        for (index, sample) in samples.enumerated() {
            let pixel = picture.pixels[index / size.width * y * picture.width + index % size.width * x].x
            #expect(abs(pixel - Float(sample) / 1023) <= Self.halfStep)
        }
    }

    @Test(.requiresMetal4, arguments: NNEDI3Network.all) func bandsChangeNothing(_ network: NNEDI3Network) throws {
        try expectSameInBands(margin: 2, network.name) { picture, bandCount in
            try bandedNode(network, bandCount: bandCount).render(
                picture, scaledSize: PixelSize(width: 2 * picture.width, height: 2 * picture.height)
            )
        }
    }

    /// The luma is a decoded plane, whose size a stream may change before Flow makes a new plan. The picture may be wrong
    /// then, but nothing may trap or loop.
    @Test(.requiresMetal4, .timeLimit(.minutes(1)), arguments: [(4, 1), (10, 1), (300, 1), (300, 8)])
    func encodesFramesOfAnotherSize(planned: Int, bandCount: Int) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let node = try bandedNode(NNEDI3Network.all[0], bandCount: bandCount)
        for (x, y) in [(2, 2), (2, 1), (1, 2)] {
            let textures = try node.configure(PixelSize(width: 64, height: planned), scaledSize: PixelSize(width: x * 64, height: y * planned))
            for (width, height) in [(64, 1), (64, planned - 1), (32, planned / 2), (64, planned + 1), (128, 2 * planned), (64, 16384)] {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Unorm, width: width, height: height, mipmapped: false)
                let frame = try #require(device.makeTexture(descriptor: descriptor))
                _ = try node.run(input: Metal4NodeTexture(texture: frame), textures: textures)
            }
        }
    }

    private func bandedNode(_ network: NNEDI3Network, bandCount: Int) throws -> TestDisplayNode {
        let host = try BandedModule.$bandCount.withValue(bandCount) {
            let host = try TestHost(BandedModule.self, resources: Bundle.module.resourceURL)
            try host.activate()
            return host
        }
        return try #require(host.displayNode(network.name))
    }

    // MARK: Precision

    /// Flat patches of some levels of 10 bits: the network does not run there, so each keeps its level. Beside
    /// them a ramp, whose windows deviate least: finite and near it.
    @Test(.requiresMetal4, arguments: NNEDI3Network.all) func flatAreasStayFlatAndRampsFinite(_ network: NNEDI3Network) throws {
        let levels = [0, 1, 4, 64, 100, 300, 512, 700, 940, 1019, 1022, 1023]
        let patch = 24
        let size = PixelSize(width: levels.count * patch, height: 2 * patch)
        let luma = TestImage(luma: (0..<size.height * size.width).map { index in
            let x = index % size.width
            return index < patch * size.width ? levels[x / patch] : 1023 * x / (size.width - 1)
        }, size: size, bitDepth: 10)
        let output = PixelSize(width: 2 * size.width, height: 2 * size.height)
        let picture = try module.node(network).render(luma, scaledSize: output)
        #expect(picture.pixels.allSatisfy { (0...1).contains($0.x) })
        // What no window reaches from other patches, or beyond the ramp's edges.
        let reach = 16
        for y in reach..<2 * patch - reach {
            for (index, level) in levels.enumerated() {
                for x in index * 2 * patch + reach..<(index + 1) * 2 * patch - reach {
                    #expect(abs(picture.pixels[y * output.width + x].x - Float(level) / 1023) <= Self.halfStep, "\(level) at \(x), \(y)")
                }
            }
            for x in reach..<output.width - reach {
                let expected = Float(x) / 2 / Float(size.width - 1)
                #expect(abs(picture.pixels[(2 * patch + y) * output.width + x].x - expected) * 255 < 1, "the ramp at \(x), \(y)")
            }
        }
    }

    // MARK: Encoding

    @Test func theLibraryHasEachNetworksKernels() throws {
        let kernels = NNEDI3Network.all.flatMap { network in ["rows_between", "both", "height", "width"].map { "\($0)_\(network.name)" } }
        #expect(try Set(library().functionNames) == Set(kernels))
    }

    private func library() throws -> any MTLLibrary {
        let url = try #require(Bundle.module.url(forResource: "NNEDI3", withExtension: "metallib"))
        return try #require(MTLCreateSystemDefaultDevice()).makeLibrary(URL: url)
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer, arguments: NNEDI3Network.all) func encodeDoesNotAllocate(_ network: NNEDI3Network) throws {
        // Not in more: past some 60 dispatches Metal grows the command buffer, which Flow reuses and this does not.
        for bandCount in [1, 3] {
            let node = try bandedNode(network, bandCount: bandCount)
            for (x, y) in [(2, 2), (2, 1), (1, 2)] {
                let allocations = try node.encodeAllocations(TestImage(width: 40, height: 160), scaledSize: PixelSize(width: x * 40, height: y * 160))
                #expect(allocations == 0, "\(bandCount) bands")
            }
        }
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        try await expectReleasesEverything(NNEDI3Module.self, type: "upscale", resources: Bundle.module.resourceURL)
    }
}

/// The networks' nodes, in `bandCount` bands.
private final class BandedModule: FlowModule {
    @TaskLocal static var bandCount = 1

    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        for network in NNEDI3Network.all { try components.register(NNEDI3Node(network: network, host: host, bandCount: Self.bandCount)) }
    }
}
