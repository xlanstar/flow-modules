import FlowModuleSDK
import Foundation
import Testing

/// goldens/, which scripts/make-goldens.py writes with DistilDRBA in PyTorch.
struct NetworkGoldens: Decodable {
    struct Case: Decodable {
        let id: String
        let source: String
        let width: Int
        let height: Int
        let scale: Double
        /// From 0.5 to 1.5, where the middle one of three frames is at 1.
        let time: Double
        let chromaLocation: UInt8?

        var size: PixelSize { PixelSize(width: width, height: height) }
    }

    struct Cuts: Decodable {
        let width: Int
        let height: Int
        /// Of each two frames in turn.
        let similarities: [Float]
    }

    let cases: [Case]
    let cuts: Cuts

    private static let directory = URL(filePath: #filePath).appending(path: "../../../goldens").standardized
    /// `nil` without goldens/.
    static let shared = (try? Data(contentsOf: directory.appending(path: "cases.json"))).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }

    static func values<Value: BitwiseCopyable>(_ file: String, as _: Value.Type) throws -> [Value] {
        let data = try Data(contentsOf: directory.appending(path: file))
        return data.withUnsafeBytes { bytes in (0..<bytes.count / MemoryLayout<Value>.stride).map { bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Value>.stride, as: Value.self) } }
    }

    /// The frames of a file of planes, one after another.
    static func frames(_ file: String, size: PixelSize, pixelFormat: VideoPixelFormat) throws -> [Planes] {
        let samples = Planes.is8Bit(pixelFormat) ? try values(file, as: UInt8.self).map(UInt16.init) : try values(file, as: UInt16.self)
        // Cb and Cr one after the other also for two planes.
        let layout = Planes.planes(of: pixelFormat, size: size).map { (count: $0.size.width * $0.size.height, components: $0.components) }
        let length = layout.reduce(0) { $0 + $1.count * $1.components }
        return stride(from: 0, to: samples.count, by: length).map { start in
            var next = start
            return Planes(size: size, pixelFormat: pixelFormat, samples: layout.map { plane in
                defer { next += plane.count * plane.components }
                guard plane.components == 2 else { return Array(samples[next..<next + plane.count]) }
                let first = next
                return (0..<plane.count).flatMap { [samples[first + $0], samples[first + plane.count + $0]] }
            })
        }
    }
}
