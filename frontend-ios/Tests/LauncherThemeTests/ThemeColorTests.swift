import CoreGraphics
import Foundation
import LauncherTheme
import Testing

/// What the colors of a theme must keep, for the built-in palettes and for any color a player picks.
@Suite struct ThemeColorTests {
    /// The background text sits on is the lightest of the three, so it is the worst case, but every one is checked.
    static func surfaces(_ c: ThemeColors) -> [ThemeColor] { [c.page, c.surface, c.surfaceRaised] }

    /// Every hue at six lightnesses and three strengths, with black, white and grays, as the native picker can return them.
    static let customColors: [ThemeColor] = {
        var all: [ThemeColor] = []
        for r in stride(from: 0, through: 255, by: 51) { for g in stride(from: 0, through: 255, by: 51) { for b in stride(from: 0, through: 255, by: 51) {
            all.append(ThemeColor(red: UInt8(r), green: UInt8(g), blue: UInt8(b)))
        } } }
        return all
    }()

    static func blend(_ top: ThemeColor, _ strength: Double, over under: ThemeColor) -> ThemeColor {
        func mix(_ a: UInt8, _ b: UInt8) -> Double { (Double(a) * strength + Double(b) * (1 - strength)) / 255 }
        return ThemeColor(clampingRed: mix(top.red, under.red), green: mix(top.green, under.green), blue: mix(top.blue, under.blue))
    }

    @Test func onlySixDigitCodesMakeAColor() {
        #expect(ThemeColor(hex: "#6EE7B7") == ThemeColor(red: 0x6E, green: 0xE7, blue: 0xB7))
        #expect(ThemeColor(hex: "#6ee7b7")?.hex == "#6EE7B7")
        for bad in ["", "#", "6EE7B7", "#6EE7B", "#6EE7B7F", "#6EE7B7FF", "#GGGGGG", "#+12345", " #6EE7B7", "#６EE7B7", "zzz"] {
            #expect(ThemeColor(hex: bad) == nil, "\(bad)")
        }
    }

    /// Wide-gamut screens report channels outside 0...1. They are saved as the nearest ordinary color.
    @Test func channelsOutsideSRGBAreClamped() {
        #expect(ThemeColor(clampingRed: 1.09, green: -0.2, blue: 0.5).hex == "#FF0080")
    }

    @Test func theDefaultIsTodaysLook() {
        let c = ThemeColors(accent: .standard, background: .standard)
        #expect([c.page, c.surface, c.surfaceRaised].map(\.hex) == ["#0E0E0F", "#1A1A1C", "#202023"])
        #expect([c.accent, c.accentText, c.highlight, c.onAccent].map(\.hex) == ["#FFF0D6", "#FFF0D6", "#FFF0D6", "#000000"])
    }

    @Test(arguments: ThemePalette.allCases, ThemeBackground.allCases)
    func everyPaletteReadsOnEveryBackground(palette: ThemePalette, background: ThemeBackground) {
        let c = ThemeColors(accent: .palette(palette), background: background)
        #expect(c.accent == palette.accent && c.accentText == palette.accent && c.highlight == palette.highlight, "a palette is shown as it is")
        for surface in Self.surfaces(c) {
            #expect(c.accentText.contrast(with: surface) >= 4.5)
            #expect(c.highlight.contrast(with: surface) >= 4.5)
        }
        #expect(c.onAccent.contrast(with: c.accent) >= 4.5)
    }

    /// Emerald is the one built-in palette that may come near a status color: the player asked for a green.
    @Test(arguments: ThemePalette.allCases)
    func noPaletteLooksLikeAStatusExceptEmerald(palette: ThemePalette) {
        for status in ThemeStatus.allCases {
            if palette != .emerald { #expect(palette.accent.distance(to: status.color) >= ThemeStatus.nearDistance, "\(status)") }
            #expect(palette.highlight.distance(to: status.color) >= ThemeStatus.nearDistance, "\(status)")
        }
        #expect(ThemeColors(accent: .palette(palette), background: .gray).resembles == (palette == .emerald ? .ready : nil))
    }

    @Test(arguments: ThemeBackground.allCases)
    func anyCustomColorStaysReadable(background: ThemeBackground) {
        for color in Self.customColors {
            let c = ThemeColors(accent: .custom(color), background: background)
            let visible = Self.surfaces(c).allSatisfy { color.contrast(with: $0) >= 3 }
            #expect((c.accent == color) == visible, "a button keeps the exact color, unless nobody could see it: \(color.hex) gives \(c.accent.hex)")
            #expect(c.onAccent.contrast(with: c.accent) >= 4.5, "\(color.hex)")
            for surface in Self.surfaces(c) {
                #expect(c.accent.contrast(with: surface) >= 3, "a filled button shows: \(c.accent.hex) on \(surface.hex)")
                // The screens draw some accent text at three-quarter strength, and it must still reach 4.5 there.
                #expect(Self.blend(c.accentText, 0.75, over: surface).contrast(with: surface) >= 4.5, "text \(color.hex) \(c.accentText.hex) on \(surface.hex)")
                #expect(c.highlight.contrast(with: surface) >= 4.5, "highlight \(color.hex) \(c.highlight.hex) on \(surface.hex)")
            }
        }
    }

    /// A color that is already readable is not touched, so what the player picked is what they see.
    @Test func aReadableCustomColorIsUsedAsItIs() {
        for hex in ["#6CC8FF", "#FFFFFF", "#FFB38A"] {
            let color = ThemeColor(hex: hex)!
            #expect(ThemeColors(accent: .custom(color), background: .gray).accentText == color)
        }
    }

    /// The matching second color keeps clear of the status colors, unless the accent is a gray, which has no matching color.
    @Test func theHighlightOfACustomColorNeverLooksLikeAStatus() {
        for color in Self.customColors {
            let c = ThemeColors(accent: .custom(color), background: .gray)
            if color.red == color.green, color.green == color.blue { #expect(c.highlight == c.accentText); continue }
            for status in ThemeStatus.allCases {
                #expect(c.highlight.distance(to: status.color) >= ThemeStatus.nearDistance, "\(color.hex) gives \(c.highlight.hex) near \(status)")
            }
        }
    }

    @Test func aCustomColorNearAStatusSaysSo() {
        func resembles(_ hex: String) -> ThemeStatus? { ThemeColors(accent: .custom(ThemeColor(hex: hex)!), background: .gray).resembles }
        #expect(resembles("#40D678") == .ready)
        #expect(resembles("#FFC040") == .warning)
        #expect(resembles("#FF6060") == .error)
        #expect(resembles("#48C9FF") == nil)
    }

    /// Black is black, and a tint is a hint of color at today's lightness, so white text reads as it does today.
    @Test func backgroundsStayDark() {
        #expect(ThemeColors(accent: .standard, background: .black).page.hex == "#000000")
        let gray = ThemeColors(accent: .standard, background: .gray), white = ThemeColor(hex: "#FFFFFF")!
        for accent in ThemePalette.allCases.map(ThemeAccent.palette) + Self.customColors.map(ThemeAccent.custom) {
            let tinted = ThemeColors(accent: accent, background: .tinted)
            for (t, g) in zip(Self.surfaces(tinted), Self.surfaces(gray)) {
                #expect(abs(t.contrast(with: white) - g.contrast(with: white)) < 0.6, "\(accent) \(t.hex)")
            }
        }
    }

    /// With a colorful accent the tint must be visible, or the option would do nothing.
    @Test(arguments: ThemePalette.allCases)
    func theTintShows(palette: ThemePalette) {
        #expect(ThemeColors(accent: .palette(palette), background: .tinted).surface != ThemeColors(accent: .palette(palette), background: .gray).surface)
    }

    /// The system's color picker also gives colors outside sRGB, and grays with one component.
    @Test func anyColorOfTheSystemPickerIsTaken() throws {
        #expect(ThemeColor(nearest: CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1))?.hex == "#336699")
        #expect(ThemeColor(nearest: CGColor(gray: 1, alpha: 1))?.hex == "#FFFFFF")
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let wide = try #require(CGColor(colorSpace: p3, components: [1, 0, 0, 1]))
        #expect(ThemeColor(nearest: wide)?.hex == "#FF0000")
    }

    /// Closed quickly, the system picker sends the color it was opened with. That is no choice, so a palette stays a palette.
    @Test func anUnchangedColorFromThePickerIsNoChoice() {
        #expect(ThemeAccent.choice(ThemePalette.ocean.accent.cgColor(), over: .palette(.ocean)) == nil)
        #expect(ThemeAccent.choice(ThemePalette.ice.accent.cgColor(), over: .palette(.ocean)) == .custom(ThemePalette.ice.accent))
    }
}
