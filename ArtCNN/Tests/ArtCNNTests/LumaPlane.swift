import FlowModuleSDK
import FlowModuleSDKTesting
import Metal

/// A decoded luma plane as Flow gives it: integers, in 16-bit samples' low bits if they have over 8.
struct LumaPlane {
    let size: PixelSize
    let bits: Int
    let samples: [UInt16]

    /// The normalized value of a sample.
    func value(_ sample: UInt16) -> Float { Float(sample) / Float((1 << bits) - 1) }

    /// What `node` makes of it in Flow for a video of `scaledSize`, as gray.
    func render(_ node: TestDisplayNode, scaledSize: PixelSize) throws -> TestImage {
        let context = NodeContext(hook: node.descriptor.hook, sourceSize: size, scaledSize: scaledSize)
        let textures = try node.configure(input: NodeSpec(size: size, pixelFormat: .r16Float), context: context)
        return try TestImage(gray: node.run(input: texture(), textures: textures))
    }

    private func texture() throws -> Metal4NodeTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: bits == 8 ? .r8Unorm : .r16Unorm, width: size.width, height: size.height, mipmapped: false
        )
        descriptor.storageMode = .shared
        guard let texture = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor) else { throw ModuleError(.failed, "no texture") }
        let region = MTLRegionMake2D(0, 0, size.width, size.height)
        if bits == 8 {
            texture.replace(region: region, mipmapLevel: 0, withBytes: samples.map(UInt8.init), bytesPerRow: size.width)
        } else {
            texture.replace(region: region, mipmapLevel: 0, withBytes: samples, bytesPerRow: size.width * 2)
        }
        return Metal4NodeTexture(texture: texture, multiplier: bits == 8 ? 1 : 65535 / Float((1 << bits) - 1))
    }
}

extension TestImage {
    /// A shared `r16Float` texture.
    fileprivate init(gray texture: any MTLTexture) {
        var values = [Float16](repeating: 0, count: texture.width * texture.height)
        let region = MTLRegionMake2D(0, 0, texture.width, texture.height)
        texture.getBytes(&values, bytesPerRow: texture.width * 2, from: region, mipmapLevel: 0)
        self.init(width: texture.width, height: texture.height, pixels: values.map { SIMD4(Float($0), Float($0), Float($0), 1) })
    }

    /// Resized as mpv's `--scale=bilinear`.
    func resized(to size: PixelSize) -> TestImage {
        /// The two texels around an output pixel's center, and the second's weight, which the GPU rounds to 1/256.
        func texels(_ position: Int, _ size: Int, _ count: Int) -> (Int, Int, Float) {
            let center = (Float(position) + 0.5) * Float(count) / Float(size) - 0.5
            let first = Int(center.rounded(.down))
            return (min(max(first, 0), count - 1), min(first + 1, count - 1), ((center - Float(first)) * 256).rounded() / 256)
        }
        let columns = (0..<size.width).map { texels($0, size.width, width) }
        let resized = (0..<size.height).flatMap { y in
            let (top, bottom, down) = texels(y, size.height, height)
            return columns.map { left, right, across in
                let (upper, lower) = (top * width, bottom * width)
                return (pixels[upper + left] * (1 - across) + pixels[upper + right] * across) * (1 - down)
                    + (pixels[lower + left] * (1 - across) + pixels[lower + right] * across) * down
            }
        }
        return TestImage(width: size.width, height: size.height, pixels: resized)
    }
}
