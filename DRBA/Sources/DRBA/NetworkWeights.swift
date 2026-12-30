import FlowModuleSDK
import Foundation
import Metal

/// The weights of v2_lite (`scripts/generate.py`, which describes the file) in a buffer, as the kernels read them.
struct NetworkWeights {
    let buffer: any MTLBuffer
    /// The offset of each layer, in the order of `Layer.all`.
    private let offsets: [Layer: Int]

    enum Layer: Hashable {
        /// The encoder's four.
        case encoder(Int)
        /// A block's two of stride 2.
        case input(block: Int), body(block: Int)
        case residual(block: Int, index: Int)
        /// A block's transposed one.
        case output(block: Int)

        /// As in the file.
        static let all: [Layer] = (0..<4).map(encoder) + Network.blocks.indices.flatMap { block in
            [input(block: block), body(block: block)] + (0..<Network.residuals).map { residual(block: block, index: $0) } + [output(block: block)]
        }
    }

    init(file: URL, device: any MTLDevice) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let layers = Layer.all
        let header = 3 + layers.count
        guard data.count >= header * 4 else { throw ModuleError(.failed, "\(file.lastPathComponent) is too short") }
        let words = data.withUnsafeBytes { bytes in (0..<header).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self)) } }
        // "DRBA", version 1.
        guard words[0] == 0x4142_5244, words[1] == 1, words[2] == layers.count else { throw ModuleError(.failed, "\(file.lastPathComponent) has another version") }
        let starts = words[3...].map(Int.init) + [data.count]

        var offsets: [Layer: Int] = [:]
        var length = 0
        for (index, layer) in layers.enumerated() {
            guard starts[index] <= starts[index + 1], starts[index + 1] <= data.count else { throw ModuleError(.failed, "\(file.lastPathComponent) is damaged") }
            offsets[layer] = length
            if case .residual(let block, _) = layer {
                let channels = Network.blocks[block].channels
                guard starts[index + 1] - starts[index] == (channels + channels * channels * 9) * 2 else { throw ModuleError(.failed, "\(file.lastPathComponent) is damaged") }
                length += (channels + channels * channels * 16) * 2
            } else {
                length += starts[index + 1] - starts[index]
            }
        }
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else { throw ModuleError(.failed, "no memory for the weights") }
        buffer.label = "DRBA weights"
        data.withUnsafeBytes { bytes in
            for (index, layer) in layers.enumerated() {
                let source = UnsafeRawBufferPointer(rebasing: bytes[starts[index]..<starts[index + 1]])
                let target = buffer.contents() + offsets[layer, default: 0]
                if case .residual(let block, _) = layer {
                    Self.transform(source, channels: Network.blocks[block].channels, to: target)
                } else {
                    target.copyMemory(from: source.baseAddress.unsafelyUnwrapped, byteCount: source.count)
                }
            }
        }
        self.buffer = buffer
        self.offsets = offsets
    }

    func address(_ layer: Layer) -> UInt64 {
        buffer.gpuAddress + UInt64(offsets[layer, default: 0])
    }

    /// From nine taps to the 16 coefficients of Winograd's F(2 x 2, 3 x 3) that Residual.metal multiplies.
    private static func transform(_ source: UnsafeRawBufferPointer, channels: Int, to target: UnsafeMutableRawPointer) {
        typealias Row = SIMD16<Float16>
        let bias = channels * 2
        target.copyMemory(from: source.baseAddress.unsafelyUnwrapped, byteCount: bias)
        // For each of 16 output channels, one row for each input channel.
        let (size, stride) = (channels * MemoryLayout<Row>.stride, MemoryLayout<Row>.stride)
        for group in 0..<channels / 16 {
            for channel in 0..<channels {
                let first = bias + group * 9 * size + channel * stride
                func tap(_ x: Int, _ y: Int) -> SIMD16<Float> { SIMD16(source.loadUnaligned(fromByteOffset: first + (3 * y + x) * size, as: Row.self)) }
                func four(_ a: SIMD16<Float>, _ b: SIMD16<Float>, _ c: SIMD16<Float>) -> InlineArray<4, SIMD16<Float>> {
                    let ends = a + c
                    return [a, 0.5 * (ends + b), 0.5 * (ends - b), c]
                }
                let rows: InlineArray<3, _> = [four(tap(0, 0), tap(1, 0), tap(2, 0)), four(tap(0, 1), tap(1, 1), tap(2, 1)), four(tap(0, 2), tap(1, 2), tap(2, 2))]
                for x in 0..<4 {
                    let column = four(rows[0][x], rows[1][x], rows[2][x])
                    for y in 0..<4 {
                        let offset = bias + (group * 16 + 4 * y + x) * size + channel * stride
                        target.storeBytes(of: Row(column[y]), toByteOffset: offset, as: Row.self)
                    }
                }
            }
        }
    }
}
