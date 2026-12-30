import CoreGraphics
import Foundation
import ImageIO
import LauncherTheme
import Testing
import UniformTypeIdentifiers

/// A photo made into the file an app icon needs, the same way on the Mac and on the iPhone.
@Suite struct ThemePictureTests {
    /// Three equal stripes, side by side: red, green, blue. `alpha` below 1 lets the background through.
    private static func stripes(_ width: Int, _ height: Int, alpha: CGFloat = 1) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i, color) in [(1.0, 0.0, 0.0), (0, 1, 0), (0, 0, 1)].enumerated() {
            context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: alpha))
            context.fill(CGRect(x: width / 3 * i, y: 0, width: width / 3, height: height))
        }
        return context.makeImage()!
    }

    private static func file(_ image: CGImage, _ type: UTType, orientation: Int = 1) -> Data {
        let data = NSMutableData(), to = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(to, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        CGImageDestinationFinalize(to)
        return data as Data
    }

    private static func pixel(_ png: Data, _ x: Int, _ y: Int) throws -> [Int] {
        let image = try #require(CGImageSourceCreateWithData(png as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return bytes.prefix(3).map(Int.init)
    }

    @Test func anyPhotoBecomesASquareOpaquePngOfItsMiddle() throws {
        for photo in [Self.stripes(900, 300), Self.stripes(6000, 2000)] {
            let png = try ThemePicture.png(from: Self.file(photo, .png))
            let source = try #require(CGImageSourceCreateWithData(png as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
            #expect(image.width == 1024 && image.height == 1024 && image.bitsPerComponent == 8)
            #expect([.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo), "an icon has no transparency")
            for x in [20, 512, 1000] { #expect(try Self.pixel(png, x, 512) == [0, 255, 0], "only the middle stripe, at \(x)") }
        }
    }

    @Test func aPhotoTakenSidewaysStandsUpright() throws {
        let png = try ThemePicture.png(from: Self.file(Self.stripes(300, 300), .tiff, orientation: 6))
        #expect(try Self.pixel(png, 512, 60) == [255, 0, 0] && Self.pixel(png, 512, 960) == [0, 0, 255], "the stripes lie across")
    }

    @Test func whatShowsThroughIsBlack() throws {
        #expect(try Self.pixel(ThemePicture.png(Self.stripes(300, 300, alpha: 0)), 512, 512) == [0, 0, 0])
    }

    @Test func aFileThatIsNoPictureIsRefused() {
        let whole = Self.file(Self.stripes(900, 900), .png)
        for data in [Data(), Data("text".utf8), whole.prefix(whole.count / 2)] {
            #expect(throws: ThemePicture.Unreadable.self) { try ThemePicture.png(from: data) }
        }
    }

    @Test func aPictureIsNamedByItsBytes() {
        #expect(ThemePicture.icon(Data("abc".utf8)) == .picture("ba7816bf8f01cfea"))
        #expect(ThemeIcon.picture("ba7816bf8f01cfea").systemName == "Picture-ba7816bf8f01cfea" && ThemeIcon.builtIn("DPad").systemName == "DPad")
        #expect(ThemeIcon(systemName: "Picture-ba7816bf8f01cfea") == .picture("ba7816bf8f01cfea") && ThemeIcon(systemName: "DPad") == .builtIn("DPad"))
    }
}
