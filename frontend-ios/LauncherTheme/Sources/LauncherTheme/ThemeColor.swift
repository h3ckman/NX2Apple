import ColorTokensKit
import Foundation
import SwiftUI

/// The library's type. An old Mac header has an `RGBColor` too, so the name needs its module.
typealias RGBColor = ColorTokensKit.RGBColor

/// A color as six sRGB hexadecimal digits, the same on every screen. Only a valid code makes one: ColorTokensKit turns an invalid
/// code into some other color without an error, so codes are checked here first.
public struct ThemeColor: Hashable, Sendable {
    public let red, green, blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) { (self.red, self.green, self.blue) = (red, green, blue) }

    /// "#RRGGBB", nothing else.
    public init?(hex: String) {
        let digits = Array(hex.utf8)
        guard digits.count == 7, digits[0] == UInt8(ascii: "#"), digits.dropFirst().allSatisfy({ isxdigit(Int32($0)) != 0 }),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: UInt8(value >> 16 & 255), green: UInt8(value >> 8 & 255), blue: UInt8(value & 255))
    }

    /// sRGB channels, 0...1. A color picker returns channels outside that range for colors only some screens show.
    public init(clampingRed red: Double, green: Double, blue: Double) {
        func byte(_ v: Double) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        self.init(red: byte(red), green: byte(green), blue: byte(blue))
    }

    /// The nearest sRGB color to what a system color picker gives. nil for a color with no RGB form, such as a pattern.
    public init?(nearest picked: CGColor) {
        guard let space = CGColorSpace(name: CGColorSpace.extendedSRGB),
              let parts = picked.converted(to: space, intent: .defaultIntent, options: nil)?.components, parts.count >= 3 else { return nil }
        self.init(clampingRed: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]))
    }

    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    public var color: Color { Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }

    public func cgColor(alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha)
    }

    /// WCAG 2 contrast, 1 to 21.
    public func contrast(with other: ThemeColor) -> Double { Double(rgb.contrastRatio(to: other.rgb)) }

    /// How different two colors look: the distance in OKLab, where black and white are 1 apart.
    public func distance(to other: ThemeColor) -> Double {
        let a = rgb.toOKLab(), b = other.rgb.toOKLab()
        return Double(((a.l - b.l) * (a.l - b.l) + (a.a - b.a) * (a.a - b.a) + (a.b - b.b) * (a.b - b.b)).squareRoot())
    }

    var rgb: RGBColor { RGBColor(r: CGFloat(red) / 255, g: CGFloat(green) / 255, b: CGFloat(blue) / 255, alpha: 1) }
    var oklch: OKLCHColor { rgb.toOKLab().toOKLCH() }

    /// The color itself when sRGB has it, else the most colorful one of the same lightness and hue that sRGB has.
    init(fitting color: OKLCHColor) {
        func inside(_ c: RGBColor) -> Bool { [c.r, c.g, c.b].allSatisfy { (-0.0005...1.0005).contains($0) } }
        var rgb = color.toRGB()
        if !inside(rgb) {
            var (low, high) = (CGFloat(0), color.c)
            for _ in 0..<12 {
                let middle = (low + high) / 2
                if inside(OKLCHColor(l: color.l, c: middle, h: color.h).toRGB()) { low = middle } else { high = middle }
            }
            rgb = OKLCHColor(l: color.l, c: low, h: color.h).toRGB()
        }
        self.init(clampingRed: Double(rgb.r), green: Double(rgb.g), blue: Double(rgb.b))
    }
}

extension ThemeColor: Codable {
    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer(), text = try box.decode(String.self)
        guard let color = ThemeColor(hex: text) else {
            throw DecodingError.dataCorruptedError(in: box, debugDescription: "expected a color as #RRGGBB, found \(text)")
        }
        self = color
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(hex)
    }
}
