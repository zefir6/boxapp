import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ImageTools {
    /// Decodes, rotates upright and downsizes. Re-encoding also drops metadata such as GPS position.
    static func jpeg(from data: Data, maxPixels: Int, quality: Double = 0.85) -> Data? {
        guard let image = downsample(data, maxPixels: maxPixels) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    static func thumbnail(from data: Data, maxPixels: Int) -> UIImage? {
        downsample(data, maxPixels: maxPixels).map(UIImage.init(cgImage:))
    }

    private static func downsample(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }
}
