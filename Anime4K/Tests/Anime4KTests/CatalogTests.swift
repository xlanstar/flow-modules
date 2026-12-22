import Anime4K
import CoreGraphics
import Foundation
import Metal
import Testing

struct CatalogTests {
    @Test func everyPassHasAPipeline() throws {
        let runner = try ShaderRunner()
        for pass in Anime4KShader.all.flatMap(\.passes) {
            _ = try runner.pipeline(pass.function)
        }
    }

    @Test func modesNameKnownShaders() {
        #expect(Anime4KMode.official.count == 12)
        for mode in Anime4KMode.official {
            #expect(mode.shaders.allSatisfy { Anime4KShader.named($0) != nil }, "\(mode.name)")
        }
    }

    /// Each pass reads only what an earlier pass of the shader saved or what mpv provides.
    @Test func passesReadWhatExists() {
        for shader in Anime4KShader.all {
            var saved: Set<String> = ["MAIN", "HOOKED"]
            for pass in shader.passes {
                #expect(pass.reads.allSatisfy(saved.contains), "\(pass.function)")
                #expect(saved.contains(pass.size.texture) || pass.size.texture == "OUTPUT", "\(pass.function)")
                saved.insert(pass.save)
            }
        }
    }

    @Test func upscalersRunAboveOnePointTwo() throws {
        let condition = try #require(Anime4KShader.named("Anime4K_Upscale_CNN_x2_M")?.condition)
        let main = CGSize(width: 1920, height: 1080)
        #expect(condition.holds(output: CGSize(width: 3840, height: 2160), texture: main))
        #expect(!condition.holds(output: CGSize(width: 2304, height: 1296), texture: main))
    }

    @Test func downscalersRunBetweenTheirBounds() throws {
        let x2 = try #require(Anime4KShader.named("Anime4K_AutoDownscalePre_x2")?.condition)
        let x4 = try #require(Anime4KShader.named("Anime4K_AutoDownscalePre_x4")?.condition)
        let native = CGSize(width: 1280, height: 720)
        #expect(x2.holds(output: CGSize(width: 1920, height: 1080), texture: native))
        #expect(!x2.holds(output: CGSize(width: 2560, height: 1440), texture: native))
        #expect(x4.holds(output: CGSize(width: 3840, height: 2160), texture: native))
        #expect(!x4.holds(output: CGSize(width: 5120, height: 2880), texture: native))
    }
}
