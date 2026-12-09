import Anime4K
import Foundation
import Testing

/// The port against mpv running Anime4K's GLSL (scripts/make-goldens.py writes goldens/; skipped without it).
struct GoldenTests {
    struct Manifest: Decodable {
        struct Case: Decodable {
            let id: String
            let shaders: [String]
            let width: Int
            let height: Int
        }

        let mpv: String
        let width: Int
        let height: Int
        let cases: [Case]
    }

    static let directory = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../goldens").standardized
    static let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: directory.appending(path: "cases.json")))

    /// The task's bar; 8-bit rounding alone would be about 59 dB, and mpv's screenshots are 16-bit.
    static let minimumPSNR = 40.0

    @Test(.enabled(if: manifest != nil, "no goldens; run scripts/make-goldens.py"))
    func matchesMPV() throws {
        let manifest = try #require(Self.manifest)
        let runner = try ShaderRunner()
        let source = try Picture(raw: Self.directory.appending(path: "source.rgb24"), UInt8.self, width: manifest.width, height: manifest.height)
        var report = ["\(manifest.mpv); PSNR of R'G'B' in dB:"]
        for golden in manifest.cases {
            let shaders = try golden.shaders.map { name in try #require(Anime4KShader.named(name), "\(name)") }
            let reference = try Picture(
                raw: Self.directory.appending(path: "\(golden.id).rgb48"), UInt16.self, width: golden.width, height: golden.height
            )
            let output = try runner.render(shaders, source: source, width: golden.width, height: golden.height)
            let psnr = output.psnr(against: reference)
            report.append(String(format: "%@ %.2f", golden.id, psnr))
            #expect(psnr >= Self.minimumPSNR, "\(golden.id): \(psnr) dB")
        }
        print(report.joined(separator: "\n"))
    }
}
