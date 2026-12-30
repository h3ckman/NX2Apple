#if os(macOS)
import AppKit
import CoreGraphics
import ImageIO
import LauncherTheme
import SwiftUI
import Testing
@testable import ShellUI

/// Settings > Appearance, driven through its controller targets, the same actions a tap runs.
@MainActor @Suite(.serialized) struct AppearanceViewTests {
    @MainActor private final class Page {
        var targets: [FocusTarget] = [], changes: [ThemeOptions] = [], usedNewIcon = 0
        private let window: NSWindow

        init(_ theme: ShellTheme) {
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 2200), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = AppearanceView(theme: theme, onChange: { [weak self] in self?.changes.append($0) }, onUseNewIcon: { [weak self] in self?.usedNewIcon += 1 })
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

    @Test func everyIconIsReachedWithAController() throws {
        let page = Page(ShellTheme()); defer { page.close() }
        for icon in BuiltInIcon.all {
            try page.press("apr.icon.\(icon.name)")
            #expect(page.changes.last == ThemeOptions(icon: icon.icon))
        }
        #expect(!page.ids.contains("apr.icon.new") && !page.ids.contains("apr.icon.useMac"))
    }

    @Test func theMacsNewIconIsOffered() throws {
        let page = Page(ShellTheme(mac: ThemeOptions(icon: .builtIn("DPad")))); defer { page.close() }
        try page.press("apr.icon.new")
        #expect(page.usedNewIcon == 1 && page.changes.isEmpty)
        let shown = Page(ShellTheme(mac: ThemeOptions(icon: .builtIn("DPad")), shownIcon: .builtIn("DPad"))); defer { shown.close() }
        #expect(!shown.ids.contains("apr.icon.new"))
    }

    @Test func everyIconHasItsPreview() {
        for icon in BuiltInIcon.all { #expect(icon.preview != nil, "\(icon.name)") }
    }

    @Test func aChoiceLeavesTheOtherOptionsOfThisDeviceAlone() throws {
        let own = ThemeOptions(accent: .palette(.orchid), background: .black, icon: .builtIn("Controller"), name: AppName("Games"))
        let page = Page(ShellTheme(mac: ThemeOptions(accent: .palette(.ocean)), device: own)); defer { page.close() }
        try page.press("apr.color.ice")
        #expect(page.changes.last == ThemeOptions(accent: .palette(.ice), background: .black, icon: own.icon, name: own.name))
        try page.press("apr.color.useMac")
        #expect(page.changes.last == ThemeOptions(background: .black, icon: own.icon, name: own.name))
        try page.press("apr.icon.useMac")
        #expect(page.changes.last == ThemeOptions(accent: .palette(.orchid), background: .black, name: own.name))
        try page.press("apr.background.useMac")
        #expect(page.changes.last == ThemeOptions(accent: .palette(.orchid), icon: own.icon, name: own.name))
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

    @Test func theNameAndAPhotoNeedAnAppFromTheMac() {
        let alone = Page(ShellTheme()); defer { alone.close() }
        #expect(!alone.ids.contains("apr.name") && !alone.ids.contains("apr.icon.choose"), "nothing would ever bring them")
        let page = Page(ShellTheme(mac: ThemeOptions())); defer { page.close() }
        #expect(page.ids.isSuperset(of: ["apr.name", "apr.icon.choose"]) && !page.ids.contains("apr.name.useMac"))
    }

    @Test func aPictureIsATileOfItsOwn() throws {
        let digest = "0123456789abcdef"
        let page = Page(ShellTheme(mac: ThemeOptions(icon: .picture(digest)), installed: InstalledLook(name: "NX2Apple", picture: digest))); defer { page.close() }
        try page.press("apr.icon.\(digest)")
        #expect(page.changes.last == ThemeOptions(icon: .picture(digest)))
        try page.press("apr.icon.new")
        #expect(page.usedNewIcon == 1)
    }

    @Test func aNameIsGivenBackToTheMac() throws {
        let page = Page(ShellTheme(mac: ThemeOptions(), device: ThemeOptions(accent: .palette(.ice), name: AppName("Kids")))); defer { page.close() }
        try page.press("apr.name.useMac")
        #expect(page.changes.last == ThemeOptions(accent: .palette(.ice)))
    }

    /// An empty field follows the Mac, and a name that cannot be used is not saved.
    @Test func whatIsTypedBecomesAName() {
        #expect(AppearanceView.nameChange("  ") == .some(nil))
        #expect(AppearanceView.nameChange(" Kids ") == .some(AppName("Kids")))
        #expect(AppearanceView.nameChange(String(repeating: "x", count: 31)) == nil)
    }

    @Test func aCropForAnIconIsASquarePng() throws {
        let context = try #require(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage()), frame = CoverCropView.cropFrameSize(in: CGSize(width: 390, height: 600), shape: .icon)
        #expect(frame.width == frame.height && frame.width == 350)
        let data = try #require(CoverCropShape.icon.render(image, viewport: .initial(imageSize: CGSize(width: 400, height: 200), viewportSize: frame), viewportSize: frame))
        let made = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(made.width == 1024 && made.height == 1024)
    }

    @Test func textsThatNameThisAppUseItsCurrentName() {
        for text in [ShellStrings.shortcutsStep(appName: "Kids"), ShellStrings.homeButtonNote(appName: "Kids"), ShellStrings.homeButtonStep(appName: "Kids")] {
            #expect(text.contains("Kids") && !text.contains("NX2Apple") && !text.contains("%"), "\(text)")
        }
    }
}
#endif
