#if os(macOS)
import AppKit
import CoreGraphics
import LauncherTheme
import SwiftUI
import Testing
@testable import ShellUI

/// Settings > Appearance, driven through its controller targets, the same actions a tap runs.
@MainActor @Suite(.serialized) struct AppearanceViewTests {
    private final class Page {
        var targets: [FocusTarget] = [], changes: [ThemeOptions] = []
        private let window: NSWindow

        init(_ theme: ShellTheme) {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 1600), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = AppearanceView(theme: theme, onChange: { [weak self] in self?.changes.append($0) })
                .coordinateSpace(name: "shell")
                .onPreferenceChange(FocusTargets.self) { [weak self] found in MainActor.assumeIsolated { self?.targets = found.filter { $0.frame.width > 1 } } }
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
        let wide = try #require(CGColor(colorSpace: #require(CGColorSpace(name: CGColorSpace.displayP3)), components: [1, 0, 0, 1]))
        #expect(AppearanceView.color(wide)?.hex == "#FF0000")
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
