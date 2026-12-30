import CoreVideo
import FlowModuleSDK
import Testing

extension Planes {
    /// An IOSurface-backed buffer with these samples, as a decoder's.
    func pixelBuffer() throws -> CVPixelBuffer {
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, pixelFormat.rawValue, attributes, &made)
        let buffer = try #require(made)
        forEachRow(of: buffer) { plane, row, start in
            let values = samples[plane][row]
            if Self.is8Bit(pixelFormat) {
                for (index, value) in values.enumerated() { start.storeBytes(of: UInt8(value), toByteOffset: index, as: UInt8.self) }
            } else {
                for (index, value) in values.enumerated() { start.storeBytes(of: value, toByteOffset: 2 * index, as: UInt16.self) }
            }
        }
        return buffer
    }

    /// The samples of `buffer`, of the layout `pixelFormat`.
    init(_ buffer: CVPixelBuffer, pixelFormat: VideoPixelFormat) {
        let size = PixelSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        self.init(size: size, pixelFormat: pixelFormat, samples: Self.planes(of: pixelFormat, size: size).map { plane in
            Array(repeating: 0, count: plane.size.width * plane.size.height * plane.components)
        })
        var read = samples
        forEachRow(of: buffer) { plane, row, start in
            for index in row {
                let offset = index - row.lowerBound
                read[plane][index] = Self.is8Bit(pixelFormat)
                    ? UInt16(start.load(fromByteOffset: offset, as: UInt8.self)) : start.load(fromByteOffset: 2 * offset, as: UInt16.self)
            }
        }
        samples = read
    }

    /// Calls `body` with the range in `samples[plane]` and the address of each row of `buffer`.
    private func forEachRow(of buffer: CVPixelBuffer, _ body: (_ plane: Int, _ row: Range<Int>, _ start: UnsafeMutableRawPointer) -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        for (index, plane) in Self.planes(of: pixelFormat, size: size).enumerated() {
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, index) else { continue }
            let count = plane.size.width * plane.components
            for y in 0..<plane.size.height {
                body(index, y * count..<(y + 1) * count, base + y * CVPixelBufferGetBytesPerRowOfPlane(buffer, index))
            }
        }
    }
}
