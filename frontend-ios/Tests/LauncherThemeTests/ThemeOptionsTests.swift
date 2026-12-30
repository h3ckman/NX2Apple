import Foundation
import LauncherTheme
import Testing

/// Which side wins: the iPhone follows the Mac, option by option, until the option is customized on the iPhone.
@Suite struct ThemeOptionsTests {
    static let mac = ThemeOptions(accent: .palette(.ocean), background: .black, icon: .builtIn("DPad"), name: AppName("Mac name"))

    @Test func nothingSetIsTodaysLook() {
        let t = ThemeOptions.resolve(mac: ThemeOptions(), device: ThemeOptions())
        #expect(t == ResolvedTheme(accent: .palette(.cream), background: .gray, icon: .standard, name: .standard))
        #expect(t.name.text == "NX2Apple")
    }

    @Test func theDeviceFollowsTheMac() {
        let t = ThemeOptions.resolve(mac: Self.mac, device: ThemeOptions())
        #expect(t == ResolvedTheme(accent: .palette(.ocean), background: .black, icon: .builtIn("DPad"), name: AppName("Mac name")!))
    }

    @Test func eachCustomizedOptionStaysOnItsOwn() {
        var device = ThemeOptions(accent: .custom(ThemeColor(hex: "#7A3FF2")!))
        var t = ThemeOptions.resolve(mac: Self.mac, device: device)
        #expect(t.accent == .custom(ThemeColor(hex: "#7A3FF2")!))
        #expect(t.background == .black && t.icon == .builtIn("DPad") && t.name.text == "Mac name", "the others still follow")

        var laterMac = Self.mac
        laterMac.accent = .palette(.violet); laterMac.background = .tinted
        t = ThemeOptions.resolve(mac: laterMac, device: device)
        #expect(t.accent == .custom(ThemeColor(hex: "#7A3FF2")!), "a later change on the Mac does not take it back")
        #expect(t.background == .tinted)

        device.accent = nil   // "Use the Mac's setting"
        #expect(ThemeOptions.resolve(mac: laterMac, device: device).accent == .palette(.violet))
    }

    @Test func anIconHasATitleInEveryLanguageOfBothApps() throws {
        let pad = try #require(BuiltInIcon(.builtIn("DPad")))
        #expect(BuiltInIcon.all.first?.icon == .standard)
        #expect(pad.title(in: "en") == "D-pad")
        #expect(pad.title(in: "pt-br") == "Direcional" && pad.title(in: "pt-BR") == "Direcional", "the Mac's code and iOS's")
        #expect(pad.title(in: "zh") == "方向键" && pad.title(in: "zh-Hans") == "方向键")
        #expect(pad.title(in: "nl") == "D-pad", "a language the launcher does not have")
        #expect(BuiltInIcon(.builtIn("FromALaterVersion")) == nil && BuiltInIcon(.picture("0123456789abcdef")) == nil)
    }

    /// Choosing the default on the iPhone is a choice too: it must not fall back to the Mac's color.
    @Test func theDefaultCanBeChosenAgainstTheMac() {
        let t = ThemeOptions.resolve(mac: Self.mac, device: ThemeOptions(accent: .standard, icon: .standard))
        #expect(t.accent == .palette(.cream) && t.icon == .standard)
    }

    @Test(arguments: [("  My games \n", "My games"), ("A", "A"), ("NX: \"quoted\" & 'more' #1", "NX: \"quoted\" & 'more' #1"), ("我的遊戲", "我的遊戲"),
                      ("👨‍👩‍👧 games", "👨‍👩‍👧 games"), (String(repeating: "👨‍👩‍👧", count: 30), String(repeating: "👨‍👩‍👧", count: 30))])
    func goodNames(typed: String, name: String) { #expect(AppName(typed)?.text == name) }

    @Test(arguments: ["", "   ", "\n", "two\nlines", "tab\there", "bell\u{7}", "line\u{2028}break", String(repeating: "x", count: 31)])
    func badNames(typed: String) { #expect(AppName(typed) == nil) }
}
