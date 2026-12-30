import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The player's own picture as the file an app icon needs: 1024 x 1024 pixels, without transparency.
public enum ThemePicture {
    public static let side = 1024

    /// The file is not a picture.
    public struct Unreadable: Error {}

    /// The middle square of a photo, upright.
    public static func png(from data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw Unreadable() }
        // ImageIO limits the longer side, and the shorter one has to fill the square
        let longer = Double(max(width, height)), shorter = Double(min(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((longer * min(1, Double(side) / shorter)).rounded(.up)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw Unreadable() }
        return try png(image)
    }

    /// The middle square of an image. What shows through it is black.
    public static func png(_ image: CGImage) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Unreadable() }
        let full = CGFloat(side), scale = full / CGFloat(min(image.width, image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: full, height: full))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (full - size.width) / 2, y: (full - size.height) / 2, width: size.width, height: size.height))
        let data = NSMutableData()
        guard let square = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw Unreadable() }
        CGImageDestinationAddImage(destination, square, nil)
        guard CGImageDestinationFinalize(destination) else { throw Unreadable() }
        return data as Data
    }

    /// The icon this file becomes.
    public static func icon(_ png: Data) -> ThemeIcon {
        .picture(SHA256.hash(data: png).prefix(8).map { String(format: "%02x", $0) }.joined())
    }
}

extension ThemeIcon {
    private static let picturePrefix = "Picture-"

    /// The name iOS knows the icon by. build_shell.sh gives a picture the same one.
    public var systemName: String {
        switch self {
        case .builtIn(let name): name
        case .picture(let digest): Self.picturePrefix + digest
        }
    }

    public init(systemName: String) {
        self = systemName.hasPrefix(Self.picturePrefix) ? .picture(String(systemName.dropFirst(Self.picturePrefix.count))) : .builtIn(systemName)
    }
}
