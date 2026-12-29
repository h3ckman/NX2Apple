#if os(macOS)
import AppKit
import LauncherTheme
import SwiftUI
import Testing
@testable import ShellUI

/// A theme changed while a screen is open recolors that screen in place: nothing is rebuilt, so scrolling, typing and open sheets stay.
@MainActor @Suite(.serialized) struct LiveThemeTests {
    /// One sample of every way the screens read the palette.
    private struct Samples: View {
        let made: () -> Void
        @State private var token = UUID()
        let seen: (UUID) -> Void
        init(made: @escaping () -> Void, seen: @escaping (UUID) -> Void) { (self.made, self.seen) = (made, seen) }
        var body: some View {
            VStack(spacing: 0) {
                Rectangle().fill(ShellPalette.cream).frame(width: 40, height: 40)                                   // a plain view
                Inner().frame(width: 40, height: 40)                                                               // a view with no inputs of its own
                Button {} label: { Color.clear.frame(width: 40, height: 40) }.buttonStyle(Style())                  // a button style
                Canvas { context, size in context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ShellPalette.cream)) }.frame(width: 40, height: 40)
                Color.clear.frame(width: 40, height: 40).modifier(Backed())                                         // a modifier
                ShellPalette.background.frame(width: 40, height: 40)
            }.onAppear { made(); seen(token) }.onChange(of: LiveTheme.shared.colors) { seen(token) }
        }
    }
    private struct Inner: View { var body: some View { ShellPalette.cream } }
    private struct Style: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.background(ShellPalette.fill) } }
    private struct Backed: ViewModifier { func body(content: Content) -> some View { content.background(ShellPalette.highlight) } }

    @Test func anOpenScreenRecolorsInPlace() throws {
        defer { LiveTheme.shared.colors = .standard }
        LiveTheme.shared.colors = .standard
        var made = 0, tokens: Set<UUID> = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 240), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Samples(made: { made += 1 }, seen: { tokens.insert($0) }))
        host.frame = NSRect(x: 0, y: 0, width: 40, height: 240)
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }

        #expect(try rows(host) == ["#FFF0D6", "#FFF0D6", "#FFF0D6", "#FFF0D6", "#FFF0D6", "#0E0E0F"])
        LiveTheme.shared.colors = ThemeColors(accent: .palette(.ocean), background: .black)
        #expect(try rows(host) == ["#48C9FF", "#48C9FF", "#48C9FF", "#48C9FF", "#F6C4F1", "#000000"])
        #expect(made == 1 && tokens.count == 1, "the screen kept its state")
    }

    /// Text on a filled button follows the accent: white on a dark color, black on a light one.
    @Test func textOnTheAccentFollowsIt() {
        defer { LiveTheme.shared.colors = .standard }
        LiveTheme.shared.colors = ThemeColors(accent: .custom(ThemeColor(hex: "#1E3A8A")!), background: .gray)
        #expect(ShellPalette.fill == ThemeColor(hex: "#1E3A8A")!.color && ShellPalette.onFill == ThemeColor(hex: "#FFFFFF")!.color)
        #expect(ShellPalette.cream != ShellPalette.fill, "too dark for text, so text uses a lighter shade")
        LiveTheme.shared.colors = .standard
        #expect(ShellPalette.onFill == ThemeColor(hex: "#000000")!.color)
    }

    /// The middle of each sample, in sRGB.
    private func rows(_ view: NSView) throws -> [String] {
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 240, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try (0..<6).map { row in
            let color = try #require(bitmap.colorAt(x: 20, y: row * 40 + 20))
            return ThemeColor(clampingRed: color.redComponent, green: color.greenComponent, blue: color.blueComponent).hex
        }
    }
}
#endif
