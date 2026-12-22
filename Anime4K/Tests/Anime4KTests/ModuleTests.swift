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
    @Test(.requiresMetal4, arguments: [
        (scale: 1.0, picture: 1.0, skipped: ["Upscale_CNN_x2_M", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (1.2, 1, ["Upscale_CNN_x2_M", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (1.5, 1.5, ["AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (2, 2, ["AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_S"]),
        (3, 3, ["AutoDownscalePre_x2"]),
        (4, 4, ["AutoDownscalePre_x2", "AutoDownscalePre_x4"]),
    ]) func leavesOutWhatTheSizeDoesNotNeed(scale: Double, picture: Double, skipped: [String]) throws {
        func size(_ scale: Double) -> PixelSize { PixelSize(width: Int(40 * scale), height: Int(20 * scale)) }
        let result = try NodeGraph(nodes: module.nodes("A", "Fast")).render(TestImage(width: 40, height: 20), output: size(scale))
        #expect(result.picture.size == size(picture))
        #expect(result.skipped == skipped.map { "\(ActiveModule.id).\($0)" })
    }

    /// The upscalers' `//!WHEN` is of the picture, the downscalers' of NATIVE: of a 40 × 20 source another node doubled,
    /// for 3x, the ×2 one if that was at a plane hook, as ArtCNN, so that NATIVE is 1.5x from it; else the ×4 one.
    @Test(.requiresMetal4, arguments: [(native: 80, skipped: ["AutoDownscalePre_x4", "Upscale_CNN_x2_S"]), (40, ["AutoDownscalePre_x2"])])
    func downscalesByNativesSize(native: Int, skipped: [String]) throws {
        let result = try NodeGraph(nodes: module.nodes("A", "Fast")).render(
            TestImage(width: 80, height: 40), nativeSize: PixelSize(width: native, height: native / 2), output: PixelSize(width: 120, height: 60)
        )
        #expect(result.picture.size == PixelSize(width: 120, height: 60))
        #expect(result.skipped == skipped.map { "\(ActiveModule.id).\($0)" })
    }

    /// The downscalers' `//!WHEN`, `//!WIDTH`, and `//!HEIGHT` at their limits for a NATIVE of 1000 × 500: both axes over
    /// 1.2 and under 2 for ×2, over 2.4 and under 4 for ×4, which halves and rounds.
    @Test(arguments: [
        (scaled: (1200, 600), x2: nil, x4: nil),
        ((1201, 600), nil, nil),
        ((1201, 601), (1201, 601), nil),
        ((1999, 999), (1999, 999), nil),
        ((1999, 1000), nil, nil),
        ((2400, 1200), nil, nil),
        ((2401, 1201), nil, (1201, 601)),
        ((3999, 1999), nil, (2000, 1000)),
        ((4000, 1999), nil, nil),
    ] as [(scaled: (Int, Int), x2: (Int, Int)?, x4: (Int, Int)?)])
    func downscalersRunAsInMPV(scaled: (Int, Int), x2: (Int, Int)?, x4: (Int, Int)?) throws {
        let nodes = try module.nodesByShader()
        for (shader, expected) in [("AutoDownscalePre_x2", x2), ("AutoDownscalePre_x4", x4)] {
            let node = try #require(nodes[shader]?.first)
            for picture in [PixelSize(width: 1000, height: 500), PixelSize(width: 2000, height: 1000)] {
                let textures = try? node.configure(
                    picture, nativeSize: PixelSize(width: 1000, height: 500), scaledSize: PixelSize(width: scaled.0, height: scaled.1)
                )
                #expect(textures?.output.size == expected.map { PixelSize(width: $0.0, height: $0.1) }, "\(shader)")
            }
        }
    }

    @Test func upscalersNeedBothAxes() throws {
        let upscaler = try #require(module.nodesByShader()["Upscale_CNN_x2_S"]?.first)
        #expect(!upscaler.runs(PixelSize(width: 40, height: 20), scaledSize: PixelSize(width: 80, height: 20)))
    }

    // MARK: Bands

    /// Every row is in one band, whose margins are in the scratch textures or beyond the picture, and the bands fit in
    /// the uniforms. Each starts at an even row, as threads compute pairs of rows.
    @Test(arguments: [0, 1, 3, 6, 7], [nil, 2, 3, 5, 16]) func bandsCoverThePicture(margin: Int, count: Int?) {
        for size in [(1, 1), (7, 13), (640, 97), (1920, 1080), (1920, 1081), (3840, 2160), (16384, 16384)] + (1...40).map({ (64, $0) }) {
            let height = Band.height(for: PixelSize(width: size.0, height: size.1), margin: margin, count: count)
            var row = 0
            var bands = 0
            while row < size.1 {
                let band = Band(from: row, height: height, margin: margin, pictureHeight: size.1, multiplier: 1)
                #expect(Int(band.origin) + Int(band.first) == row && band.nextRow > row && Int(band.origin) + height <= size.1, "\(size)")
                #expect(row % 2 == 0 && band.origin % 2 == 0, "\(size)")
                #expect(band.origin == 0 || band.first >= margin, "\(size)")
                #expect(Int(band.origin) + height == size.1 || height - Int(band.end) >= margin, "\(size)")
                row = band.nextRow
                bands += 1
            }
            #expect(row == size.1 && bands <= count ?? 16, "\(size)")
            #expect(bands * MemoryLayout<Band>.stride <= 256)
        }
    }

    @Test(.requiresMetal4, arguments: Anime4KShader.cnns) func bandsChangeNothing(_ shader: Anime4KShader) throws {
        try expectSameInBands(margin: #require(shader.margin), shader.name) { picture, bandCount in
            try bandedNode(shader, bandCount: bandCount).render(
                picture, scaledSize: PixelSize(width: 2 * picture.width, height: 2 * picture.height)
            )
        }
    }

    private func bandedNode(_ shader: Anime4KShader, bandCount: Int) throws -> TestDisplayNode {
        let host = try BandedModule.$bandCount.withValue(bandCount) {
            let host = try TestHost(BandedModule.self, resources: Bundle.module.resourceURL)
            try host.activate()
            return host
        }
        return try #require(host.displayNode(shader.name))
    }

    // MARK: Clamp_Highlights

    /// mpv's pictures cannot show it: alone, it changes nothing. One channel, as `//!COMPONENTS 1`.
    @Test(.requiresMetal4) func statisticsAreTheBrightestOfFiveByFive() throws {
        var image = TestImage(width: 12, height: 10, fill: SIMD4(0.1, 0.1, 0.1, 1))
        image.pixels[4 * 12 + 6] = SIMD4(0.9, 0.6, 0.3, 1)
        let statistics = try clamp(at: .main).render(image)
        #expect(statistics.storage == .float(.r16Float))
        for (index, pixel) in statistics.pixels.enumerated() {
            let isNear = abs(index % 12 - 6) <= 2 && abs(index / 12 - 4) <= 2
            #expect(abs(pixel.x - (isNear ? 0.6555 : 0.1)) < 0.001, "\(index % 12), \(index / 12)")
        }
    }

    /// Where the luma is above the statistics, R, G, and B fall by the same to them; elsewhere the picture stays.
    @Test(.requiresMetal4) func clampsLumaToTheStatistics() throws {
        let color = SIMD4<Float>(0.9, 0.6, 0.3, 1)
        let statistics = TestImage(width: 2, height: 1, pixels: [SIMD4(repeating: 0.5), SIMD4(repeating: 0.7)], storage: .float(.r16Float))
        let output = try clamp(at: .preKernel).render(TestImage(width: 2, height: 1, fill: color), bindings: ["STATSMAX": statistics])
        for (pixel, expected) in zip(output.pixels, [color - 0.1555, color]) {
            for channel in 0..<3 {
                #expect(abs(pixel[channel] - expected[channel]) < 0.001)
            }
        }
    }

    private func clamp(at hook: Hook) throws -> TestDisplayNode {
        try #require(module.nodesByShader()["Clamp_Highlights"]?.first { $0.descriptor.hook == hook })
    }

    // MARK: Half precision

    /// A 10-bit limited-range ramp with codes below black and above white, over flat patches of some of its levels: a patch
    /// stays flat, within 1.5 steps of 8 bits of its level. mpv moves dark blue by 1 step too: the networks do.
    @Test(.requiresMetal4) func flatAreasStayFlatAndFinite() throws {
        let levels = [40, 64, 68, 76, 100, 200, 500, 940, 980].map { Float($0 - 64) / 876 }
        let patch = 48
        let width = levels.count * patch
        let ramp = (0..<width).map { Float(40 + 940 * $0 / (width - 1) - 64) / 876 }
        let pixels = (0..<2 * patch * width).map { index in
            SIMD4<Float>(repeating: index < patch * width ? levels[index % width / patch] : ramp[index % width])
        }
        let picture = try NodeGraph(nodes: module.nodes("A+A", "HQ"))
            .render(TestImage(width: width, height: 2 * patch, pixels: pixels), output: PixelSize(width: 2 * width, height: 4 * patch)).picture
        #expect(picture.pixels.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        for (index, level) in levels.enumerated() {
            // The middle, which the convolutions do not reach from other patches.
            let start = (x: index * 2 * patch + 40, y: 40)
            for y in start.y..<start.y + 16 {
                for x in start.x..<start.x + 16 {
                    let pixel = picture.pixels[y * 2 * width + x]
                    // Upscaling differs only among the four pixels of a source pixel.
                    let first = picture.pixels[(start.y + y % 2) * 2 * width + start.x + x % 2]
                    for channel in 0..<3 {
                        #expect(abs(pixel[channel] - first[channel]) * 255 < 0.1, "\(level) at \(x), \(y)")
                        #expect(abs(pixel[channel] - level) * 255 < 1.5, "\(level) at \(x), \(y)")
                    }
                }
            }
        }
    }

    // MARK: Encoding

    /// So that Flow, which looks for a saved texture in the entry first, never takes another entry's.
    @Test func modesSaveWhatTheyBind() throws {
        for mode in Anime4KMode.official {
            var saved: Set<String> = []
            for node in try module.nodes(mode.name, mode.quality) {
                #expect(saved.isSuperset(of: node.descriptor.bindings), "\(mode): \(node.id)")
                if let name = node.descriptor.savedTexture { saved.insert(name) }
            }
        }
    }

    @Test func theLibraryHasTheCatalogsKernels() throws {
        #expect(try Set(library().functionNames) == Set(Anime4KShader.all.flatMap(\.dispatches).map(\.function)))
    }

    private func library() throws -> any MTLLibrary {
        let url = try #require(Bundle.module.url(forResource: "Anime4K", withExtension: "metallib"))
        return try #require(MTLCreateSystemDefaultDevice()).makeLibrary(URL: url)
    }

    @Test(.requiresMetal4) func dispatchesFitTheirKernels() throws {
        let library = try library()
        for shader in Anime4KShader.all {
            let kernels = shader.dispatches.map { dispatch in
                ExpectedKernel(function: dispatch.function, scratch: dispatch.textures.map { if case .scratch(let index) = $0 { index } else { nil } })
            }
            try expectKernelsFit(kernels, scratchCount: shader.scratch.count, library: library, shader.id)
        }
    }

    @Test(.requiresMetal4, .requiresNoDebugLayer)
    func encodeDoesNotAllocate() throws {
        let image = TestImage(width: 40, height: 20)
        for node in try module.nodesByShader().values.joined() {
            let bindings = Dictionary(uniqueKeysWithValues: node.descriptor.bindings.map { ($0, image) })
            let size = try #require([1.5, 3].map { PixelSize(width: Int(40 * $0), height: Int(20 * $0)) }.first {
                node.runs(image.size, scaledSize: $0)
            }, "\(node.id) runs at no size")
            let allocations = try node.encodeAllocations(image, scaledSize: size, bindings: bindings)
            #expect(allocations == 0, "\(node.id)")
        }
        // Not in more bands: past some 60 dispatches Metal grows the command buffer, which Flow reuses and this does not.
        for shader in Anime4KShader.cnns {
            let allocations = try bandedNode(shader, bandCount: 3).encodeAllocations(
                TestImage(width: 40, height: 160), scaledSize: PixelSize(width: 80, height: 320)
            )
            #expect(allocations == 0, "\(shader.name) in bands")
        }
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        try await expectReleasesEverything(Anime4KModule.self, type: "mode", resources: Bundle.module.resourceURL)
    }
}

/// The CNNs' nodes, in `bandCount` bands.
private final class BandedModule: FlowModule {
    @TaskLocal static var bandCount = 1

    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        for shader in Anime4KShader.cnns { try components.register(Anime4KNode(shader: shader, host: host, bandCount: Self.bandCount)) }
    }
}
