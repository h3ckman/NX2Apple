import AppKit
import LauncherTheme
import SwiftUI
import XCTest
@testable import NX2Apple
@testable import NXLauncher

/// The launcher draws in the theme's colors (LiveTheme, frontend-ios/LauncherTheme) and follows a change at once.
@MainActor final class LauncherThemeColorsTests: IsolatedDefaultsTestCase {
    override func tearDown() {
        LiveTheme.shared.colors = .standard
        super.tearDown()
    }

    private var frontend: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    private func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB)!
        return ThemeColor(clampingRed: c.redComponent, green: c.greenComponent, blue: c.blueComponent).hex
    }
    private func hex(_ color: Color) -> String { hex(NSColor(color)) }

    /// tokens.json holds the standard look, the shared package the same one for both apps.
    func testTheStandardThemeIsTheDesignTokens() throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: frontend.appendingPathComponent("design-tokens/tokens.json"))) as? [String: Any]
        let colors = try XCTUnwrap(json?["color"] as? [String: Any])
        func token(_ path: String) throws -> String {
            var at: Any? = colors
            for part in path.split(separator: ".") { at = (at as? [String: Any])?[String(part)] }
            return try XCTUnwrap((at as? [String: Any])?["$value"] as? String, path)
        }
        let standard = ThemeColors.standard
        for (path, themed, drawn) in [("background", standard.page, DS.Color.nsBackground), ("surface", standard.surface, DS.Color.nsSurface),
                                      ("surfaceRaised", standard.surfaceRaised, DS.Color.nsSurfaceRaised), ("accent", standard.accent, DS.Color.nsAccent),
                                      ("accentOn", standard.onAccent, DS.Color.nsAccentOn), ("accentText", standard.accentText, DS.Color.nsAccentText),
                                      ("highlight", standard.highlight, DS.Color.nsHighlight), ("status.info", standard.accentText, DS.Color.nsStatusInfo),
                                      ("symbol.accent", standard.accentText, DS.Color.nsSymbolAccent)] {
            XCTAssertEqual(themed.hex, try token(path), path)
            XCTAssertEqual(hex(drawn), try token(path), path)
        }
        XCTAssertEqual(ThemeStatus.ready.color.hex, try token("status.ready"))
        XCTAssertEqual(ThemeStatus.warning.color.hex, try token("status.warning"))
        XCTAssertEqual(ThemeStatus.error.color.hex, try token("status.error"))
    }

    /// The controls a shade above the surface keep the values they had before there were themes.
    func testTheStandardControlsAreUnchanged() {
        for (color, expected) in [(LauncherPalette.secondaryFill, "#202023"), (LauncherPalette.secondaryHover, "#2A2A2E"), (LauncherPalette.secondaryPressed, "#353539"),
                                  (LauncherPalette.menuFill, "#202023"), (LauncherPalette.dropdownFill, "#202023"), (LauncherPalette.segmentTrack, "#242427"),
                                  (LauncherPalette.cream, "#FFF0D6"), (LauncherPalette.focusRing, "#FFF0D6"), (LauncherPalette.segmentSelectedText, "#000000"),
                                  (LauncherPalette.switchOnKnob, "#000000")] {
            XCTAssertEqual(hex(color), expected)
        }
    }

    func testAThemeRecolorsEverythingButTheStatusColors() {
        let status = [DS.Color.nsStatusReady, DS.Color.nsStatusWarning, DS.Color.nsStatusError].map { hex($0) }
        let theme = ThemeColors(accent: .custom(ThemeColor(hex: "#2563EB")!), background: .tinted)
        LiveTheme.shared.colors = theme
        XCTAssertEqual(hex(DS.Color.background), theme.page.hex)
        XCTAssertEqual(hex(LauncherPalette.backgroundNSColor), theme.page.hex)
        XCTAssertEqual(hex(LauncherPalette.secondaryFill), theme.surfaceRaised.hex)
        for fill in [DS.Color.accent, LauncherPalette.cream, LauncherPalette.segmentSelected, LauncherPalette.switchOnTrack] { XCTAssertEqual(hex(fill), "#2563EB") }
        for onFill in [DS.Color.accentOn, LauncherPalette.onCream, LauncherPalette.segmentSelectedText, LauncherPalette.switchOnKnob, DSButtonForeground.primary] {
            XCTAssertEqual(hex(onFill), "#FFFFFF", "white on a dark accent")
        }
        for text in [DS.Color.accentText, LauncherPalette.accent, LauncherPalette.focusRing, DS.Color.symbolAccent, DS.Color.statusInfo] {
            XCTAssertEqual(hex(text), theme.accentText.hex, "the chosen blue is too dark for text")
        }
        XCTAssertEqual([DS.Color.nsStatusReady, DS.Color.nsStatusWarning, DS.Color.nsStatusError].map { hex($0) }, status)
        // each step of a control stays lighter than the one before
        let steps = [LauncherPalette.secondaryFill, LauncherPalette.secondaryHover, LauncherPalette.secondaryPressed].map { NSColor($0).usingColorSpace(.sRGB)!.brightnessComponent }
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(Set(steps).count, 3)
    }

    private struct Samples: View {
        let made: () -> Void
        var body: some View {
            VStack(spacing: 0) {
                DS.Color.accent.frame(width: 40, height: 40)
                Inner().frame(width: 40, height: 40)
                Color.clear.frame(width: 40, height: 40).modifier(Backed())
                LauncherPalette.background.frame(width: 40, height: 40)
            }.onAppear(perform: made)
        }
    }
    private struct Inner: View { var body: some View { LauncherPalette.cream } }
    private struct Backed: ViewModifier { func body(content: Content) -> some View { content.background(LauncherPalette.accent) } }

    func testAnOpenScreenRecolorsInPlace() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("macOS 13 rebuilds the window instead") }
        var made = 0
        let host = NSHostingView(rootView: Samples { made += 1 })
        let window = OffscreenWindow(size: NSSize(width: 40, height: 160))
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        XCTAssertEqual(try rows(host), ["#FFF0D6", "#FFF0D6", "#FFF0D6", "#0E0E0F"])
        LiveTheme.shared.colors = ThemeColors(accent: .palette(.ocean), background: .black)
        XCTAssertEqual(try rows(host), ["#48C9FF", "#48C9FF", "#48C9FF", "#000000"])
        XCTAssertEqual(made, 1, "the screen kept its state")
    }

    func testTheWindowBehindTheScreenFollows() throws {
        let window = OffscreenWindow(size: NSSize(width: 40, height: 40))
        window.contentView = NSHostingView(rootView: LauncherWindowChrome())
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(hex(window.backgroundColor), "#0E0E0F")
        LiveTheme.shared.colors = ThemeColors(accent: .standard, background: .black)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(hex(window.backgroundColor), "#000000")
    }

    private func rows(_ view: NSView) throws -> [String] {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 160, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try (0..<4).map { row in
            let color = try XCTUnwrap(bitmap.colorAt(x: 20, y: row * 40 + 20))   // its channels are sRGB already
            return ThemeColor(clampingRed: color.redComponent, green: color.greenComponent, blue: color.blueComponent).hex
        }
    }

    // MARK: how the screens use the colors

    private func lines(matching pattern: String) throws -> [String] {
        let regex = try NSRegularExpression(pattern: pattern)
        var found: [String] = []
        for target in ["NXLauncher", "NX2Apple"] {
            let files = FileManager.default.enumerator(at: frontend.appendingPathComponent("Sources/" + target), includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for file in files where file.pathExtension == "swift" {
                for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated()
                where regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    found.append("\(file.lastPathComponent):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        return found
    }

    /// A theme color kept in a `static let` would stay the color of the moment it was first read.
    func testNoThemeColorIsKept() throws {
        var themed: [String] = []
        for file in ["LauncherPalette.swift", "Generated/DesignTokens.swift"] {
            let text = try String(contentsOf: frontend.appendingPathComponent("Sources/NXLauncher/" + file), encoding: .utf8)
            themed += text.matches(of: #/static var (\w+): (?:SwiftUI\.)?(?:Color|NSColor)/#).map { String($0.1) }
        }
        XCTAssertTrue(themed.contains("accent") && themed.contains("card") && themed.contains("nsBackground"), "\(themed)")
        let kept = try lines(matching: #"static let .*\b(LauncherPalette|DS\.Color)\.("# + themed.joined(separator: "|") + #")\b"#)
        XCTAssertEqual(kept, [], "use `static var … { … }`")
    }

    /// The accent as a fill may be darker than text can be. Text and symbols take `DS.Color.accentText` (`LauncherPalette.accent`),
    /// and what is written on the fill takes `accentOn` (`onCream`), never the page's color.
    func testTextUsesTheReadableAccent() throws {
        XCTAssertEqual(try lines(matching: #"(foregroundStyle|foregroundColor|\.tint)\(.*\b(LauncherPalette\.cream|DS\.Color\.accent)\b"#), [])
        XCTAssertEqual(try lines(matching: #"foregroundStyle\(.*LauncherPalette\.background\b"#), [])
    }
}
