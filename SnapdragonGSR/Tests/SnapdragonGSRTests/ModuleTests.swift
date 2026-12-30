@testable import SnapdragonGSR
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

    @Test func hasTwoTypes() {
        #expect(module.host.nodeTypes.map(\.id) == ["\(ActiveModule.id).sgsr", "\(ActiveModule.id).quicksrnet"])
        #expect(module.host.nodeTypes.map(\.title) == ["Snapdragon GSR", "QuickSRNet"])
        #expect(module.host.nodeTypes.allSatisfy { $0.graph == .display })
        #expect(module.host.displayNodes.isEmpty)
        // The ranges and defaults of the GLSL.
        #expect(module.sgsr.parameters == [
            NodeParameter(name: "variant", title: "Variant", kind: .choice(["RGB", "Luma"]), defaultValue: .string("RGB")),
            NodeParameter(name: "sharpness", title: "Sharpness", kind: .number(1...8, isInteger: false), defaultValue: .double(2)),
            NodeParameter(name: "threshold", title: "Edge Threshold", kind: .number(0...32, isInteger: false), defaultValue: .double(8)),
        ])
        #expect(module.quickSRNet.parameters == [
            NodeParameter(name: "model", title: "Model", kind: .choice(["Small", "Medium"]), defaultValue: .string("Small")),
        ])
    }

    @Test func makesTheNodesOfTheParameters() throws {
        #expect(try module.sgsr.make().map(\.id) == ["\(ActiveModule.id).sgsr_rgb"])
        #expect(try module.node(.rgb).descriptor.hook == .main)
        #expect(try module.node(.luma).descriptor.hook == .plane(.luma))
        for (arguments, model) in [([:], "small"), (["model": .string("Medium")], "medium")] as [([String: PropertyValue], String)] {
            let nodes = try module.quickSRNet.make(arguments)
            #expect(nodes.map(\.id) == ["x2", "x3", "x4"].map { "\(ActiveModule.id).quicksrnet_\(model)_\($0)" })
            #expect(nodes.allSatisfy { $0.descriptor.hook == .main })
        }
    }

    @Test(.requiresMetal4) func updatesSharpnessAndThresholdInPlace() throws {
        let picture = noise(width: 40, height: 24)
        let scaled = PixelSize(width: 80, height: 48)
        let node = try module.node(.rgb)
        let before = try node.render(picture, scaledSize: scaled)
        #expect(module.sgsr.update([node], with: ["variant": .string("RGB"), "sharpness": .double(5), "threshold": .double(1)]))
        let after = try node.render(picture, scaledSize: scaled)
        #expect(after.pixels != before.pixels)
        #expect(try after.pixels == module.node(.rgb, sharpness: 5, threshold: 1).render(picture, scaledSize: scaled).pixels)
        // Another hook.
        #expect(!module.sgsr.update([node], with: ["variant": .string("Luma")]))
        #expect(try !module.quickSRNet.update(module.quickSRNet.make(), with: ["model": .string("Medium")]))
    }

    // MARK: Sizes

    /// `//!WHEN`: both axes larger. The output is as large as the video in the output, where its samples stay.
    @Test(arguments: SGSRNode.Variant.allCases) func sgsrScalesUpToTheOutput(_ variant: SGSRNode.Variant) throws {
        let node = try module.node(variant)
        let format: TextureFormat = variant == .rgb ? .rgba16Float : .r16Float
        let input = NodeSpec(size: PixelSize(width: 100, height: 50), pixelFormat: format, offset: SIMD2(0.25, -0.5))
        for (width, height, runs) in [(100, 50, false), (101, 50, false), (100, 51, false), (99, 80, false), (101, 51, true), (355, 200, true)] {
            let scaled = PixelSize(width: width, height: height)
            let context = NodeContext(hook: node.descriptor.hook, nativeSize: input.size, scaledSize: scaled)
            let output = try? node.configure(input: input, context: context).output
            #expect(output == (runs ? NodeSpec(size: scaled, pixelFormat: format, offset: input.offset) : nil), "\(scaled)")
        }
    }

    /// `//!WHEN` of each scale, of which the largest that would run does; and none after it.
    @Test(arguments: ["Small", "Medium"], [
        (scaled: (100, 50), scale: nil), ((120, 60), nil), ((121, 60), nil), ((120, 61), nil), ((121, 61), 2), ((220, 200), 2), ((400, 110), 2),
        ((221, 111), 3), ((320, 160), 3), ((321, 161), 4), ((2000, 1000), 4),
    ] as [(scaled: (Int, Int), scale: Int?)]) func oneScaleRuns(model: String, _ size: (scaled: (Int, Int), scale: Int?)) throws {
        var picture = PixelSize(width: 100, height: 50)
        var ran: [String] = []
        // As Flow runs them, one after another.
        for node in try module.quickSRNet.make(["model": .string(model)]) {
            guard let textures = try? node.configure(picture, scaledSize: PixelSize(width: size.scaled.0, height: size.scaled.1)) else { continue }
            #expect(textures.output.pixelFormat == .rgba16Float)
            picture = textures.output.size
            ran.append(node.id)
        }
        #expect(ran == (size.scale.map { ["\(ActiveModule.id).quicksrnet_\(model.lowercased())_x\($0)"] } ?? []))
        let scale = size.scale ?? 1
        #expect(picture == PixelSize(width: 100 * scale, height: 50 * scale))
    }

    @Test func leavesOutWhatMetalHasNoTextureFor() throws {
        let node = try module.node(QuickSRNetShader.all[0])
        for (width, runs) in [(8192, true), (8193, false)] {
            #expect(node.runs(PixelSize(width: width, height: 100), scaledSize: PixelSize(width: 17000, height: 200)) == runs, "\(width)")
        }
    }

    /// `render` fails for a pixel left unwritten.
    @Test(.requiresMetal4, arguments: [(1, 1), (2, 1), (1, 3), (41, 23), (33, 17)]) func writesEveryPixel(width: Int, height: Int) throws {
        let picture = TestImage(width: width, height: height, fill: SIMD4(repeating: 0.5))
        for shader in QuickSRNetShader.all {
            let size = PixelSize(width: shader.scale * width, height: shader.scale * height)
            let output = try module.node(shader).render(picture, scaledSize: size)
            #expect(output.size == size, "\(shader.name)")
            // The networks ignore alpha, which stays.
            #expect(output.pixels.allSatisfy { $0.w == 0.5 }, "\(shader.name)")
        }
        let size = PixelSize(width: 2 * width + 1, height: 3 * height)
        for variant in SGSRNode.Variant.allCases {
            let output = try module.node(variant).render(picture, scaledSize: size)
            #expect(output.size == size, "\(variant)")
        }
    }

    @Test(.requiresMetal4, arguments: QuickSRNetShader.all) func bandsChangeNothing(_ shader: QuickSRNetShader) throws {
        try expectSameInBands(margin: #require(shader.dispatches[0].margin), shader.name) { picture, bandCount in
            try bandedNode(shader, bandCount: bandCount).render(
                picture, scaledSize: PixelSize(width: shader.scale * picture.width, height: shader.scale * picture.height)
            )
        }
    }

    private func bandedNode(_ shader: QuickSRNetShader, bandCount: Int) throws -> TestDisplayNode {
        let host = try BandedModule.$bandCount.withValue(bandCount) {
            let host = try TestHost(BandedModule.self, resources: Bundle.module.resourceURL)
            try host.activate()
            return host
        }
        return try #require(host.displayNode("quicksrnet_\(shader.name)"))
    }

    // MARK: Values

    /// Flat areas have no edges, at any threshold: also where a sum of differences of 0 is divided by.
    @Test(.requiresMetal4, arguments: SGSRNode.Variant.allCases, [0.0, 8]) func sgsrKeepsFlatAreas(_ variant: SGSRNode.Variant, threshold: Double) throws {
        let node = try module.node(variant, sharpness: 8, threshold: threshold)
        for level in [0, 0.1, 0.5, 1] as [Float] {
            let picture = TestImage(width: 9, height: 7, fill: SIMD4(level, level, level, 1))
            let output = try node.render(picture, scaledSize: PixelSize(width: 31, height: 20))
            #expect(output.pixels.allSatisfy { abs($0.x - level) < 0.001 }, "\(level)")
        }
    }

    @Test(.requiresMetal4, arguments: SGSRNode.Variant.allCases) func sgsrStaysInRange(_ variant: SGSRNode.Variant) throws {
        let output = try module.node(variant, sharpness: 8, threshold: 0).render(noise(width: 64, height: 64), scaledSize: PixelSize(width: 200, height: 200))
        #expect(output.pixels.allSatisfy { (0...1).contains($0.x) })
        if variant == .rgb { #expect(output.pixels.allSatisfy { (0...1).contains($0.y) && (0...1).contains($0.z) && $0.w == 1 }) }
    }

    /// Patches of some levels of 10 bits: in 0–1, and each flat and near its level.
    @Test(.requiresMetal4, arguments: QuickSRNetShader.all) func flatAreasStayFlatAndFinite(_ shader: QuickSRNetShader) throws {
        let levels = [0, 1, 4, 64, 100, 300, 512, 700, 940, 1019, 1022, 1023].map { Float($0) / 1023 }
        let patch = 48
        let size = PixelSize(width: levels.count * patch, height: patch)
        let pixels = (0..<size.height * size.width).map { index in
            let value = levels[index % size.width / patch]
            return SIMD4(value, value, value, 1)
        }
        let scale = shader.scale
        let output = PixelSize(width: scale * size.width, height: scale * size.height)
        let picture = try module.node(shader).render(TestImage(width: size.width, height: size.height, pixels: pixels), scaledSize: output)
        var worst: Float = 0
        for (index, level) in levels.enumerated() {
            // The middle, which the convolutions do not reach from other patches.
            let start = (x: scale * (index * patch + 16), y: scale * 16)
            for y in start.y..<start.y + 16 * scale {
                for x in start.x..<start.x + 16 * scale {
                    let pixel = picture.pixels[y * output.width + x]
                    // Only the pixels of a source pixel may differ.
                    let first = picture.pixels[(start.y + y % scale) * output.width + start.x + x % scale]
                    for channel in 0..<3 {
                        #expect(pixel[channel] == first[channel], "\(level) at \(x), \(y)")
                        worst = max(worst, abs(pixel[channel] - level) * 255)
                    }
                }
            }
        }
        print("\(shader.name): flat areas at most \(worst)/255 off")
        #expect(picture.pixels.allSatisfy { pixel in (0..<3).allSatisfy { (0...1).contains(pixel[$0]) } })
        #expect(worst < 1)
    }

    private func noise(width: Int, height: Int) -> TestImage {
        TestImage(width: width, height: height, pixels: (0..<width * height).map { _ in SIMD4(.random(in: 0...1), .random(in: 0...1), .random(in: 0...1), 1) })
    }

    // MARK: Encoding

    @Test func theLibraryHasTheKernels() throws {
        #expect(try Set(library().functionNames) == Set(QuickSRNetShader.all.flatMap(\.dispatches).map(\.function) + ["sgsr_rgb", "sgsr_luma"]))
    }

    private func library() throws -> any MTLLibrary {
        let url = try #require(Bundle.module.url(forResource: "SnapdragonGSR", withExtension: "metallib"))
        return try #require(MTLCreateSystemDefaultDevice()).makeLibrary(URL: url)
    }

    @Test(.requiresMetal4) func dispatchesFitTheirKernels() throws {
        let library = try library()
        for shader in QuickSRNetShader.all {
            let kernels = shader.dispatches.map { dispatch in
                ExpectedKernel(function: dispatch.function, scratch: dispatch.textures.map { if case .scratch(let index) = $0 { index } else { nil } })
            }
            try expectKernelsFit(kernels, scratchCount: shader.scratchCount, library: library, shader.name)
        }
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer, arguments: QuickSRNetShader.all) func encodeDoesNotAllocate(_ shader: QuickSRNetShader) throws {
        // Not in more: past some 20 dispatches of this many textures, whatever the network, Metal grows the command buffer,
        // which Flow reuses and this does not.
        for bandCount in [1, 2] {
            let allocations = try bandedNode(shader, bandCount: bandCount).encodeAllocations(
                TestImage(width: 40, height: 160), scaledSize: PixelSize(width: 40 * shader.scale, height: 160 * shader.scale)
            )
            #expect(allocations == 0, "\(bandCount) bands")
        }
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer, arguments: SGSRNode.Variant.allCases) func encodeDoesNotAllocate(_ variant: SGSRNode.Variant) throws {
        #expect(try module.node(variant).encodeAllocations(TestImage(width: 40, height: 30), scaledSize: PixelSize(width: 80, height: 60)) == 0)
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1)), arguments: ["sgsr", "quicksrnet"]) func releasesEverythingAfterDeactivation(type: String) async throws {
        try await expectReleasesEverything(SnapdragonGSRModule.self, type: type, resources: Bundle.module.resourceURL)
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
        for node in QuickSRNetNode.nodes(host: host, bandCount: Self.bandCount, where: { _ in true }) { try components.register(node) }
    }
}
