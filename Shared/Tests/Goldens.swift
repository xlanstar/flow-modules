import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Testing

/// A module's goldens/, which its scripts/make-goldens.py writes with mpv.
struct Goldens {
    private struct Manifest: Decodable {
        struct Picture: Decodable {
            let id: String
            let width: Int
            let height: Int
        }

        let sources: [Picture]
        let cases: [Picture]
    }

    private let directory: URL
    private let sizes: [String: PixelSize]

    /// `nil` without goldens/. `testFile` is `#filePath` in `<module>/Tests/<target>/`.
    init?(testFile: String) {
        directory = URL(filePath: testFile).appending(path: "../../../goldens").standardized
        guard let data = try? Data(contentsOf: directory.appending(path: "cases.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else { return nil }
        sizes = Dictionary(uniqueKeysWithValues: (manifest.sources + manifest.cases).map {
            ($0.id, PixelSize(width: $0.width, height: $0.height))
        })
    }

    /// Of a source or a case.
    func size(_ id: String) throws -> PixelSize {
        try #require(sizes[id], "no golden \(id); run scripts/make-goldens.py")
    }

    /// mpv's picture of a case.
    func reference(_ id: String) throws -> TestImage {
        try rgb("\(id).rgb48", UInt16.self, size: size(id))
    }

    /// The RGB file as RGBA with alpha 1.
    func rgb<Channel: FixedWidthInteger & UnsignedInteger & BitwiseCopyable>(
        _ file: String, _: Channel.Type, size: PixelSize
    ) throws -> TestImage {
        let samples = try samples(file, Channel.self, count: size.width * size.height * 3).map { Float($0) / Float(Channel.max) }
        let pixels = stride(from: 0, to: samples.count, by: 3).map { SIMD4(samples[$0], samples[$0 + 1], samples[$0 + 2], 1) }
        return TestImage(width: size.width, height: size.height, pixels: pixels)
    }

    /// The file's little-endian integers.
    func samples<Sample: FixedWidthInteger & BitwiseCopyable>(_ file: String, _: Sample.Type, count: Int) throws -> [Sample] {
        let data = try Data(contentsOf: directory.appending(path: file))
        try #require(data.count == count * MemoryLayout<Sample>.stride, "\(file): wrong size")
        return data.withUnsafeBytes { bytes in
            (0..<count).map { Sample(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Sample>.stride, as: Sample.self)) }
        }
    }
}

/// How far a picture's R, G, and B are from a reference's, both clamped to 0–1 as mpv's screenshots are.
struct PictureDifference: CustomStringConvertible {
    /// In dB.
    let psnr: Double
    /// In steps of 8 bits.
    let largest: Double

    /// Of the pixels `includes` returns true for.
    init(_ picture: TestImage, _ reference: TestImage, where includes: (_ x: Int, _ y: Int) -> Bool = { _, _ in true }) {
        precondition(picture.size == reference.size, "pictures of different sizes")
        var sum = 0.0
        var count = 0
        var largest = 0.0
        for index in picture.pixels.indices where includes(index % picture.width, index / picture.width) {
            let difference = picture.pixels[index].clamped(lowerBound: .zero, upperBound: .one) - reference.pixels[index]
            for channel in 0..<3 {
                sum += Double(difference[channel] * difference[channel])
                largest = max(largest, Double(abs(difference[channel])) * 255)
            }
            count += 3
        }
        psnr = 10 * log10(Double(count) / sum)
        self.largest = largest
    }

    var description: String { String(format: "%.2f dB, at most %.2f/255 off", psnr, largest) }
}
