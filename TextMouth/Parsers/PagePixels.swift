import CoreGraphics

// MARK: - A Page's Pixels

/// The pixels of a picture of a page as numbers, row by row from the top, for
/// what is found out about a page without text recognition: where its ink is
/// (`PageInk`), and its plain areas (`PlainAreas`).
struct PagePixels {
    /// The size, in pixels: the picture's own, or less.
    let width: Int
    let height: Int
    /// The pixels: one byte each for grays, 0 for black, and four each for
    /// colours, red, green, blue, and one that means nothing.
    let bytes: [UInt8]

    /// `image`, reduced to `maximumPixels` when it has more; nil when it has
    /// none, or Core Graphics cannot draw it.
    init?(of image: CGImage, atMost maximumPixels: Int, inColour: Bool) {
        let count = CGFloat(image.width) * CGFloat(image.height)
        guard count > 0 else { return nil }
        let scale = min(1, (CGFloat(maximumPixels) / count).squareRoot())
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        let bytesPerPixel = inColour ? 4 : 1
        var bytes = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * bytesPerPixel,
                space: inColour ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray(),
                bitmapInfo: (inColour ? CGImageAlphaInfo.noneSkipLast : .none).rawValue
            ) else { return false }
            context.interpolationQuality = scale < 1 ? .medium : .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}
