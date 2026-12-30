import ColorTokensKit
import CoreGraphics
import Foundation

/// The colors that mean something in the launcher. They are the same in every theme (color.status in frontend/design-tokens/tokens.json).
public enum ThemeStatus: CaseIterable, Sendable {
    case ready, warning, error

    /// Closer than this, a color can be taken for a status. The launcher's cream is 0.158 from the nearest one.
    public static let nearDistance = 0.15

    public var color: ThemeColor {
        switch self {
        case .ready: ThemeColor(red: 0x40, green: 0xD6, blue: 0x78)
        case .warning: ThemeColor(red: 0xFF, green: 0xC7, blue: 0x3D)
        case .error: ThemeColor(red: 0xFF, green: 0x6B, blue: 0x66)
        }
    }
}

/// The built-in color pairs. Their names are saved in the theme files, so a name never changes its meaning.
public enum ThemePalette: String, CaseIterable, Codable, Sendable {
    case cream, arcade, ocean, violet, lagoon, emerald, blush, ice, orchid

    /// Buttons, selection and focus.
    public var accent: ThemeColor { pair.0 }
    /// The matching second color: section headings and progress bars.
    public var highlight: ThemeColor { pair.1 }

    private var pair: (ThemeColor, ThemeColor) {
        func c(_ value: UInt32) -> ThemeColor { ThemeColor(red: UInt8(value >> 16 & 255), green: UInt8(value >> 8 & 255), blue: UInt8(value & 255)) }
        return switch self {
        case .cream: (c(0xFFF0D6), c(0xFFF0D6))
        case .arcade: (c(0xFB9EDD), c(0x0ECFE7))
        case .ocean: (c(0x48C9FF), c(0xF6C4F1))
        case .violet: (c(0xCCADFF), c(0x8EE1E6))
        case .lagoon: (c(0x8EE1E6), c(0xFB9EDD))
        case .emerald: (c(0x6EE7B7), c(0xCCADFF))
        case .blush: (c(0xFFC2D5), c(0x93BEFF))
        case .ice: (c(0xBAD5FF), c(0xCCADFF))
        case .orchid: (c(0xE8A4F7), c(0x67C5FF))
        }
    }
}

public enum ThemeAccent: Hashable, Sendable {
    case palette(ThemePalette)
    case custom(ThemeColor)

    public static let standard = ThemeAccent.palette(.cream)

    public var color: ThemeColor {
        switch self {
        case .palette(let palette): palette.accent
        case .custom(let color): color
        }
    }

    /// What a system color picker sent, as a choice. nil when it is the color already there, which the picker sends when it is closed quickly.
    public static func choice(_ picked: CGColor, over current: ThemeAccent) -> ThemeAccent? {
        guard let color = ThemeColor(nearest: picked), color != current.color else { return nil }
        return .custom(color)
    }
}

public enum ThemeBackground: String, CaseIterable, Codable, Sendable {
    /// Today's dark gray, pure black, and the dark gray with a hint of the accent.
    case gray, black, tinted

    public static let standard = ThemeBackground.gray
}

/// Every color a theme changes, worked out so that text stays readable whatever accent is chosen.
public struct ThemeColors: Hashable, Sendable {
    /// For text. The screens draw some of it at three-quarter strength, which then still has WCAG's 4.5 for normal text.
    public static let minimumTextContrast = 7.3
    /// For a filled button or a selection against what is behind it: WCAG's minimum for controls.
    public static let minimumFillContrast = 3.0

    public let page, surface, surfaceRaised: ThemeColor
    /// A button's or a selection's fill: the exact color chosen, or a lighter shade of one too dark to see on the background.
    public let accent: ThemeColor
    /// Text and symbols on the accent: black or white, whichever reads better.
    public let onAccent: ThemeColor
    /// The accent for text, symbols and outlines on a background. A color too dark for that is lighter here.
    public let accentText: ThemeColor
    /// The matching second color, for section headings and progress bars.
    public let highlight: ThemeColor
    /// The status color the accent can be taken for, if any.
    public let resembles: ThemeStatus?

    public static let standard = ThemeColors(accent: .standard, background: .standard)

    public init(accent choice: ThemeAccent, background: ThemeBackground) {
        let chosen = choice.color
        (page, surface, surfaceRaised) = Self.backgrounds(background, accent: chosen)
        let behind = [page, surface, surfaceRaised]
        accent = Self.readable(chosen.oklch, unchanged: chosen, on: behind, contrast: Self.minimumFillContrast)
        let black = ThemeColor(red: 0, green: 0, blue: 0), white = ThemeColor(red: 255, green: 255, blue: 255)
        onAccent = accent.contrast(with: black) >= accent.contrast(with: white) ? black : white
        accentText = Self.readable(chosen.oklch, unchanged: chosen, on: behind, contrast: Self.minimumTextContrast)
        highlight = switch choice {
        case .palette(let palette): palette.highlight
        case .custom: Self.matching(accentText, on: behind)
        }
        resembles = ThemeStatus.allCases.filter { chosen.distance(to: $0.color) < ThemeStatus.nearDistance }
            .min { chosen.distance(to: $0.color) < chosen.distance(to: $1.color) }
    }

    private static func backgrounds(_ background: ThemeBackground, accent: ThemeColor) -> (ThemeColor, ThemeColor, ThemeColor) {
        let gray = (ThemeColor(red: 0x0E, green: 0x0E, blue: 0x0F), ThemeColor(red: 0x1A, green: 0x1A, blue: 0x1C), ThemeColor(red: 0x20, green: 0x20, blue: 0x23))
        switch background {
        case .gray: return gray
        case .black: return (ThemeColor(red: 0, green: 0, blue: 0), ThemeColor(red: 0x12, green: 0x12, blue: 0x13), ThemeColor(red: 0x1A, green: 0x1A, blue: 0x1C))
        case .tinted:
            // Today's lightness with a little of the accent's hue. A pale accent gives a paler tint, and a gray one gives none.
            let (hue, strength) = (accent.oklch.h, min(accent.oklch.c / 0.08, 1) * 0.024)
            func tint(_ base: ThemeColor) -> ThemeColor { ThemeColor(fitting: OKLCHColor(l: base.oklch.l, c: strength, h: hue)) }
            return (tint(gray.0), tint(gray.1), tint(gray.2))
        }
    }

    /// The color, or the first lighter shade of it that reads on all of `backgrounds`.
    private static func readable(_ color: OKLCHColor, unchanged: ThemeColor, on backgrounds: [ThemeColor], contrast: Double) -> ThemeColor {
        func reads(_ c: ThemeColor) -> Bool { backgrounds.allSatisfy { c.contrast(with: $0) >= contrast } }
        if reads(unchanged) { return unchanged }
        for lightness in stride(from: color.l, through: 1, by: 0.01) {
            let lighter = ThemeColor(fitting: OKLCHColor(l: lightness, c: color.c, h: color.h))
            if reads(lighter) { return lighter }
        }
        return ThemeColor(red: 255, green: 255, blue: 255)
    }

    /// A color as light as `accent` and as nearly opposite on the color wheel as the status colors allow.
    /// A gray has no hue to match, so it is its own highlight.
    private static func matching(_ accent: ThemeColor, on backgrounds: [ThemeColor]) -> ThemeColor {
        let base = accent.oklch
        guard base.c >= 0.02 else { return accent }
        // Light and pale enough for sRGB to have the color at every hue.
        let (lightness, chroma) = (max(base.l, 0.78), min(max(base.c, 0.06), 0.13))
        for away in stride(from: 0.0, through: 120, by: 10) {
            for turn in [180 - away, 180 + away] {
                let turned = OKLCHColor(l: lightness, c: chroma, h: base.h + turn)
                let candidate = readable(turned, unchanged: ThemeColor(fitting: turned), on: backgrounds, contrast: minimumTextContrast)
                if ThemeStatus.allCases.allSatisfy({ candidate.distance(to: $0.color) >= ThemeStatus.nearDistance }) { return candidate }
            }
        }
        return accent
    }
}
