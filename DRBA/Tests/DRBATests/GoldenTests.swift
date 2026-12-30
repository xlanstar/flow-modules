@testable import DRBA
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

private let networkCases = NetworkGoldens.shared?.cases.filter { $0.id.hasPrefix("network") } ?? []
private let planeCases = NetworkGoldens.shared?.cases.filter { $0.id.hasPrefix("plane") } ?? []

/// Against DistilDRBA itself (scripts/make-goldens.py writes goldens/; skipped without it).
@Suite(.enabled(if: NetworkGoldens.shared != nil, "no goldens; run scripts/make-goldens.py"), .requiresMetal4, .serialized)
struct GoldenTests {
    /// The network in 32 bits against its half precision here: at worst 62.93 dB.
    static let minimumPSNR = 60.0
    /// Of the flow of each block in its own pixels, and of the mask from 0 to 1 (RMS): at worst 0.0216 and 0.0053.
    static let maximumFlowError = 0.03
    static let maximumMaskError = 0.008

    @Test(arguments: networkCases) func matchesDistilDRBA(_ golden: NetworkGoldens.Case) throws {
        let frames = try NetworkGoldens.frames("\(golden.source).planes", size: golden.size, pixelFormat: .p410)
        let run = try InterpolatorRun(size: golden.size, pixelFormat: .p410, color: ColorInfo(matrix: 1, range: .full), isHalved: golden.scale < 1)
        try interpolate(golden, frames, run)

        // Each block, to find errors.
        for (index, level) in run.interpolator.layout.levels.enumerated() {
            let channels = Network.blocks[index].outputSlices * 4
            let values = run.values(at: level.output, count: level.size.width * level.size.height * channels, as: Float16.self)
            let expected = try NetworkGoldens.values("\(golden.id).block\(index)", as: Float.self)
            var (flow, mask) = (0.0, 0.0)
            for pixel in 0..<level.size.width * level.size.height {
                for channel in 0..<4 { flow += pow(Double(Float(values[pixel * channels + channel]) - expected[pixel * 13 + channel]), 2) }
                mask += pow(Double(sigmoid(Float(values[pixel * channels + channels - 4])) - sigmoid(expected[pixel * 13 + 4])), 2)
            }
            let count = Double(level.size.width * level.size.height)
            (flow, mask) = ((flow / count / 4).squareRoot(), (mask / count).squareRoot())
            print(String(format: "%@, block %d: flow %.4f pixels, mask %.5f off (RMS)", golden.id, index, flow, mask))
            #expect(flow <= Self.maximumFlowError)
            #expect(mask <= Self.maximumMaskError)
        }

        let rgb = try NetworkGoldens.values("\(golden.id).rgb48", as: UInt16.self)
        let result = run.result()
        var difference = Difference()
        for pixel in 0..<golden.width * golden.height {
            // 10 bits in the high ones of 16.
            let codes = SIMD3(Float(result.samples[0][pixel]), Float(result.samples[1][2 * pixel]), Float(result.samples[1][2 * pixel + 1])) / 64
            let (y, cb, cr) = (codes.x / 1023, (codes.y - 512) / 1023, (codes.z - 512) / 1023)
            let (red, blue) = (y + 1.5748 * cr, y + 1.8556 * cb)
            let green = (y - 0.2126 * red - 0.0722 * blue) / 0.7152
            for (channel, value) in [red, green, blue].enumerated() {
                difference.add(min(max(value, 0), 1), Float(rgb[pixel * 3 + channel]) / 65535)
            }
        }
        print("\(golden.id): \(difference)")
        #expect(difference.psnr >= Self.minimumPSNR)
    }

    @Test(arguments: planeCases) func mergesPlanesOfOtherLayouts(_ golden: NetworkGoldens.Case) throws {
        let pixelFormat = try #require(["nv12": .nv12, "p010": .p010, "p210": .p210, "yuv420p10": VideoPixelFormat.yuv420p10][String(golden.id.dropFirst("plane-".count))])
        let frames = try NetworkGoldens.frames("\(golden.source).planes", size: golden.size, pixelFormat: pixelFormat)
        let run = try InterpolatorRun(size: golden.size, pixelFormat: pixelFormat, color: ColorInfo(matrix: 1, chromaLocation: golden.chromaLocation))
        try interpolate(golden, frames, run)
        let merged = try NetworkGoldens.values("\(golden.id).merged", as: Float.self)
        // Samples as Metal reads them, and those of 10 bits in the low ones up to 1.
        let range: Float = pixelFormat == .nv12 ? 255 : 65535
        let scale: Float = pixelFormat == .yuv420p10 ? 65535 / 1023 : 1
        var next = 0
        for (plane, samples) in run.result().samples.enumerated() {
            var difference = Difference()
            let isPair = plane == 1 && pixelFormat != .yuv420p10
            let count = isPair ? samples.count / 2 : samples.count
            for index in samples.indices {
                let expected = isPair ? next + index / 2 + index % 2 * count : next + index
                difference.add(Float(samples[index]) / range * scale, merged[expected] * scale)
            }
            next += samples.count
            print("\(golden.id), plane \(plane): \(difference)")
            // 8 bits round by up to half a step, which alone is 58.9 dB.
            #expect(difference.psnr >= (pixelFormat == .nv12 ? 58 : Self.minimumPSNR))
        }
    }

    /// Real cuts, a dissolve, a fade, and flashes, against `check_scene`.
    @Test func findsTheCutsOfCheckScene() throws {
        let cuts = try #require(NetworkGoldens.shared).cuts
        let size = PixelSize(width: cuts.width, height: cuts.height)
        let run = try InterpolatorRun(size: size, pixelFormat: .yuv444p, color: ColorInfo(matrix: 1, range: .full))
        let frames = try NetworkGoldens.frames("cuts.yuv", size: size, pixelFormat: .yuv444p).map(run.upload)
        var (largest, found) = (Float(0), 0)
        for (index, expected) in cuts.similarities.enumerated() {
            let window = [index, index, index + 1, min(index + 2, frames.count - 1)]
            // New indices, or it would leave out the blocks after a cut, and the selection.
            try run.run(window.map { frames[$0] }, indices: window.map { UInt64(10 * index + $0) }, position: 0.6)
            let slot = Int(run.selection.slots.1)
            let rows = run.values(at: run.interpolator.layout.similarities, count: Network.frameCount * Network.thumbnailSize, as: Float.self)
            let similarity = rows[slot * Network.thumbnailSize..<(slot + 1) * Network.thumbnailSize].reduce(0, +) / Float(Network.thumbnailSize)
            largest = max(largest, abs(similarity - expected))
            let isCut = run.interpolator.layout.change(slot: slot).isCut
            #expect(isCut == (expected < 0.3 ? 1 : 0), "\(index): \(similarity), not \(expected)")
            found += Int(isCut)
        }
        print("cuts: \(found) in \(frames.count) frames, similarity at most \(largest) off")
        #expect(found > 0)
        #expect(largest < 0.01)
    }

    /// The output at the golden's time, from its three frames.
    private func interpolate(_ golden: NetworkGoldens.Case, _ frames: [Planes], _ run: InterpolatorRun) throws {
        let textures = try frames.map(run.upload)
        // The current frame is the first or the middle one; the fourth of the window is not used.
        let window = golden.time < 1 ? [0, 0, 1, 2] : [0, 1, 2, 2]
        try run.run(window.map { textures[$0] }, indices: window.map { UInt64($0 + 7) }, position: golden.time.truncatingRemainder(dividingBy: 1))
    }

    private func sigmoid(_ value: Float) -> Float { 1 / (1 + exp(-value)) }
}

/// Of values from 0 to 1.
struct Difference: CustomStringConvertible {
    private var sum = 0.0
    private var count = 0
    private(set) var largest = 0.0

    mutating func add(_ value: Float, _ reference: Float) {
        let difference = Double(abs(value - reference))
        sum += difference * difference
        count += 1
        largest = max(largest, difference * 255)
    }

    var psnr: Double { 10 * log10(Double(count) / sum) }
    var description: String { String(format: "%.2f dB, at most %.2f/255 off", psnr, largest) }
}
