#if os(macOS)
import AppKit
import CoreGraphics
import LauncherTheme
import SwiftUI
import Testing
@testable import ShellUI

/// Settings > Appearance, driven through its controller targets, the same actions a tap runs.
@MainActor @Suite(.serialized) struct AppearanceViewTests {
    @MainActor private final class Page {
        var targets: [FocusTarget] = [], changes: [ThemeOptions] = []
        private let window: NSWindow

        init(_ theme: ShellTheme) {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 1600), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = AppearanceView(theme: theme, onChange: { [weak self] in self?.changes.append($0) })
                .coordinateSpace(name: "shell")
                .onPreferenceChange(FocusTargets.self) { [weak self] in self?.targets = $0.filter { $0.frame.width > 1 } }
            window.contentView = NSHostingView(rootView: view)
            window.orderBack(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        }
        func close() { window.close() }
        func press(_ id: String) throws { try #require(targets.first { $0.id == id }, "\(id) cannot be reached").activate() }
        var ids: Set<String> { Set(targets.map(\.id)) }
    }

    @Test func everyColorAndBackgroundIsReachedWithAController() throws {
        let page = Page(ShellTheme()); defer { page.close() }
        for palette in ThemePalette.allCases {
            try page.press("apr.color.\(palette.rawValue)")
            #expect(page.changes.last == ThemeOptions(accent: .palette(palette)))
        }
        for background in ThemeBackground.allCases {
            try page.press("apr.background.\(background.rawValue)")
            #expect(page.changes.last == ThemeOptions(background: background))
        }
        #expect(!page.ids.contains("apr.color.useMac") && !page.ids.contains("apr.background.useMac"), "nothing to give back yet")
    }

    @Test func aChoiceLeavesTheOtherOptionsOfThisDeviceAlone() throws {
        let own = ThemeOptions(accent: .palette(.orchid), background: .black, icon: .builtIn("Gamepad"), name: AppName("Games"))
        let page = Page(ShellTheme(mac: ThemeOptions(accent: .palette(.ocean)), device: own)); defer { page.close() }
        try page.press("apr.color.ice")
        #expect(page.changes.last == ThemeOptions(accent: .palette(.ice), background: .black, icon: own.icon, name: own.name))
        try page.press("apr.color.useMac")
        #expect(page.changes.last == ThemeOptions(background: .black, icon: own.icon, name: own.name))
        try page.press("apr.background.useMac")
        #expect(page.changes.last == ThemeOptions(accent: .palette(.orchid), icon: own.icon, name: own.name))
    }

    /// iOS's color picker also gives colors outside sRGB, and grays with one component.
    @Test func anyColorOfTheSystemPickerIsTaken() throws {
        #expect(AppearanceView.color(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1))?.hex == "#336699")
        #expect(AppearanceView.color(CGColor(gray: 1, alpha: 1))?.hex == "#FFFFFF")
        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let wide = try #require(CGColor(colorSpace: p3, components: [1, 0, 0, 1]))
        #expect(AppearanceView.color(wide)?.hex == "#FF0000")
    }

    /// Closed quickly, the system picker sends the color it was opened with. That is no choice, so a palette stays a palette.
    @Test func anUnchangedColorFromThePickerIsNoChoice() {
        #expect(AppearanceView.choice(ThemePalette.ocean.accent.cgColor(), over: .palette(.ocean)) == nil)
        #expect(AppearanceView.choice(ThemePalette.ice.accent.cgColor(), over: .palette(.ocean)) == .custom(ThemePalette.ice.accent))
    }

    /// The cards of a settings page go with the page behind them. The standard background keeps the system's own.
    @Test func theCardsFollowTheBackground() {
        defer { LiveTheme.shared.colors = .standard }
        LiveTheme.shared.colors = ThemeColors(accent: .palette(.ocean), background: .gray)
        #expect(ShellPalette.card == nil)
        for background in [ThemeBackground.black, .tinted] {
            let colors = ThemeColors(accent: .palette(.ocean), background: background)
            LiveTheme.shared.colors = colors
            #expect(ShellPalette.card == colors.surfaceRaised.color)
        }
    }

    /// The portrait library fades its artwork into black, today's look, and into the page when the page has a color of its own.
    @Test func theLibraryFadesIntoTheBackground() {
        defer { LiveTheme.shared.colors = .standard }
        for (background, expected) in [(ThemeBackground.gray, "#000000"), (.black, "#000000"), (.tinted, ThemeColors(accent: .palette(.ocean), background: .tinted).page.hex)] {
            LiveTheme.shared.colors = ThemeColors(accent: .palette(.ocean), background: background)
            #expect(ShellPalette.backdrop == ThemeColor(hex: expected)!.color, "\(background)")
        }
    }

    @Test func theSettingsRowShowsOnlyWhereTheAppCanChangeItsTheme() {
        #expect(!ShellActions().supportsTheme)
        #expect(ShellActions(onChangeTheme: { _ in }).supportsTheme)
    }

    @Test func theOpenPageTakesTheController() {
        #expect(FocusLayer.isLive("apr.color.ocean", under: .appearance))
        #expect(!FocusLayer.isLive("shs.appearance", under: .appearance), "the settings below it are not reached")
    }
}
#endif
