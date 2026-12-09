@testable import Anime4K
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

/// The module's nodes, run as Flow runs them, against mpv running Anime4K's GLSL (goldens/, as GoldenTests).
@MainActor
struct NodeGoldenTests {
    nonisolated static let enabled = GoldenTests.manifest != nil && TestDisplayNode.supportsMetal4

    let host: TestHost

    init() throws {
        host = try TestHost(entry: { FlowModuleSDK.entry(Anime4KModule.self, host: $0, module: $1, error: $2) }, resources: TestResources.directory())
        try host.activate()
    }

    /// Each shader of mode A by its nodes alone, then the whole mode at each output size.
    @Test(.enabled(if: enabled, "no goldens or no Metal 4")) func matchMPV() throws {
        let manifest = try #require(GoldenTests.manifest)
        let runner = try ShaderRunner()
        let source = try Picture(raw: GoldenTests.directory.appending(path: "source.rgb24"), UInt8.self, width: manifest.width, height: manifest.height)
        let input = try runner.texture(source)
        let shaders = ModuleTests.modeA.map { name in
            ("shader-Anime4K_\(name)", host.displayNodes.filter { $0.id.hasPrefix("dev.lanstar.anime4k.\(name).") })
        }
        let modes = manifest.cases.filter { $0.id.hasPrefix("mode-A-HQ-") }.map { ($0.id, host.displayNodes) }
        #expect(modes.count == 5)
        var report = ["Nodes against \(manifest.mpv); PSNR of R'G'B' in dB:"]
        for (id, nodes) in shaders + modes {
            let golden = try #require(manifest.cases.first { $0.id == id })
            let reference = try Picture(
                raw: GoldenTests.directory.appending(path: "\(id).rgb48"), UInt16.self, width: golden.width, height: golden.height
            )
            let picture = try NodeGraph(nodes: nodes).render(input, output: PixelSize(width: golden.width, height: golden.height)).picture
            let psnr = try runner.scale(picture, width: golden.width, height: golden.height).psnr(against: reference)
            report.append(String(format: "%@ %.2f", id, psnr))
            #expect(psnr >= GoldenTests.minimumPSNR, "\(id): \(psnr) dB")
        }
        print(report.joined(separator: "\n"))
    }

    /// Flow leaves out the shaders `//!WHEN` turns off, as mpv.
    @Test(.enabled(if: TestDisplayNode.supportsMetal4)) func modeALeavesOutWhatItDoesNotNeed() throws {
        let runner = try ShaderRunner()
        let input = try runner.texture(Picture(width: 16, height: 8, pixels: [Float](repeating: 0.5, count: 16 * 8 * 4)))
        let graph = NodeGraph(nodes: host.displayNodes)
        let at1x = try graph.render(input, output: PixelSize(width: 16, height: 8))
        #expect(Set(at1x.skipped.map { $0.split(separator: ".")[3] }) == ["Upscale_CNN_x2_VL", "AutoDownscalePre_x2", "AutoDownscalePre_x4", "Upscale_CNN_x2_M"])
        #expect((at1x.picture.width, at1x.picture.height) == (16, 8))
        let at3x = try graph.render(input, output: PixelSize(width: 48, height: 24))
        #expect(Set(at3x.skipped.map { $0.split(separator: ".")[3] }) == ["AutoDownscalePre_x2"])
        #expect((at3x.picture.width, at3x.picture.height) == (48, 24))
    }
}
