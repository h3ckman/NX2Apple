import Foundation
import LauncherTheme
import Testing
@testable import ShellHost
import ShellUI

private struct NoLauncher: GameLauncher { func launch(_ game: LaunchableGame) async throws {} }

/// The theme files in the app's Documents: the Mac writes one, this app the other (frontend-ios/LauncherTheme/Schemas).
@MainActor @Suite struct ThemeHostTests {
    private final class Seen: @unchecked Sendable { var colors: [ThemeColors] = []; var log: [String] = []; var icon = ThemeIcon.standard; var refuses = false; var saved = 0; var installed = InstalledLook.standard }

    private func model(_ box: Sandbox, _ seen: Seen) -> ShellHostModel {
        var config = box.config()
        config.applyTheme = { seen.colors.append($0) }
        config.logLine = { seen.log.append($0) }
        config.shownIcon = { seen.icon }
        config.installedLook = { seen.installed }
        config.lookSaved = { seen.saved += 1 }
        config.showIcon = { icon in
            if seen.refuses { throw CocoaError(.featureUnsupported) }
            seen.icon = icon
        }
        return ShellHostModel(config: config, launcher: NoLauncher())
    }
    private func file(_ box: Sandbox, _ name: String) -> URL { box.appData.deletingLastPathComponent().appendingPathComponent(name) }
    private func macSends(_ options: ThemeOptions, _ box: Sandbox) throws { try ThemeFile.encode(options).write(to: file(box, ThemeFile.fromMac)) }

    @Test func withNoFilesTheAppLooksAsItDoesToday() throws {
        let box = try Sandbox(), seen = Seen(), model = model(box, seen)
        #expect(model.theme == ShellTheme(mac: nil, device: ThemeOptions()))
        #expect(seen.colors.last == .standard && seen.log == [])
        #expect(!FileManager.default.fileExists(atPath: file(box, ThemeFile.fromDevice).path), "nothing is written before something is chosen")
    }

    @Test func theAppFollowsTheMacUntilAnOptionIsChosenHere() throws {
        let box = try Sandbox(), seen = Seen()
        try macSends(ThemeOptions(accent: .palette(.ocean), background: .black), box)
        let model = model(box, seen)
        #expect(seen.colors.last == ThemeColors(accent: .palette(.ocean), background: .black))

        model.changeTheme(ThemeOptions(accent: .palette(.orchid)))
        #expect(seen.colors.last == ThemeColors(accent: .palette(.orchid), background: .black))
        #expect(try ThemeFile.decode(Data(contentsOf: file(box, ThemeFile.fromDevice))).options == ThemeOptions(accent: .palette(.orchid)), "only what was chosen here")

        try macSends(ThemeOptions(accent: .palette(.violet), background: .tinted), box)
        model.reload()
        #expect(seen.colors.last == ThemeColors(accent: .palette(.orchid), background: .tinted), "the Mac's later change reaches the other option only")

        let again = self.model(box, seen)
        #expect(again.theme.device == ThemeOptions(accent: .palette(.orchid)), "kept when the app starts again")
        again.changeTheme(ThemeOptions())
        #expect(seen.colors.last == ThemeColors(accent: .palette(.violet), background: .tinted), "given back to the Mac")
    }

    @Test func anIconChosenHereShowsAtOnce() async throws {
        let box = try Sandbox(), seen = Seen(), model = model(box, seen)
        #expect(model.theme.shownIcon == .standard && model.theme.newIcon == nil)
        model.changeTheme(ThemeOptions(icon: .builtIn("DPad")))
        await model.iconChange?.value
        #expect(seen.icon == .builtIn("DPad") && model.theme.shownIcon == .builtIn("DPad"))
        #expect(try ThemeFile.decode(Data(contentsOf: file(box, ThemeFile.fromDevice))).options.icon == .builtIn("DPad"))
    }

    /// iOS shows an alert with every switch, so a new choice on the Mac waits for a tap.
    @Test func theMacsNewIconWaitsForATap() async throws {
        let box = try Sandbox(), seen = Seen()
        try macSends(ThemeOptions(icon: .builtIn("PixelRocket")), box)
        let model = model(box, seen)
        #expect(seen.icon == .standard && model.theme.newIcon == .builtIn("PixelRocket"))
        model.changeTheme(ThemeOptions(background: .black))
        await model.iconChange?.value
        #expect(seen.icon == .standard, "a new background is not a yes to the icon")
        model.useNewIcon()
        await model.iconChange?.value
        #expect(seen.icon == .builtIn("PixelRocket") && model.theme.newIcon == nil)
        #expect(model.theme.device.icon == nil, "it still follows the Mac")
    }

    @Test func anIconIosRefusesSaysSoAndIsOfferedAgain() async throws {
        let box = try Sandbox(), seen = Seen(), model = model(box, seen)
        seen.refuses = true
        model.changeTheme(ThemeOptions(icon: .builtIn("DPad")))
        await model.iconChange?.value
        #expect(model.theme.shownIcon == .standard && model.theme.newIcon == .builtIn("DPad"))
        #expect(model.notice != nil && seen.log.last?.contains("DPad") == true)
    }

    @Test func anIconThisAppDoesNotHaveIsNotOffered() throws {
        let box = try Sandbox(), seen = Seen()
        try macSends(ThemeOptions(icon: .builtIn("FromALaterVersion")), box)
        let model = model(box, seen)
        #expect(model.theme.newIcon == nil && seen.log.last?.contains("FromALaterVersion") == true)
    }

    @Test func aDamagedFileChangesNothingAndIsLogged() throws {
        let box = try Sandbox(), seen = Seen()
        try macSends(ThemeOptions(accent: .palette(.ocean)), box)
        let model = model(box, seen)
        try Data("{".utf8).write(to: file(box, ThemeFile.fromMac))
        model.reload()
        #expect(model.theme.mac == ThemeOptions(accent: .palette(.ocean)))
        #expect(seen.log.count == 1 && seen.log[0].contains(ThemeFile.fromMac) && seen.log[0].contains("damaged"))
        try Data(#"{"version":9}"#.utf8).write(to: file(box, ThemeFile.fromMac))
        model.reload()
        #expect(model.theme.mac == ThemeOptions(accent: .palette(.ocean)) && seen.log.last?.contains("version 9") == true)
    }

    @Test func anOptionThisAppDoesNotKnowIsLogged() throws {
        let box = try Sandbox(), seen = Seen()
        try Data(#"{"version":1,"accent":{"palette":"neon"},"background":"black"}"#.utf8).write(to: file(box, ThemeFile.fromMac))
        let model = model(box, seen)
        #expect(model.theme.mac == ThemeOptions(background: .black) && seen.log.first?.contains("accent") == true)
    }

    @Test func aChoiceThatCannotBeSavedSaysSo() throws {
        let box = try Sandbox(), seen = Seen(), model = model(box, seen)
        // A folder with something in it sits where the file goes, so the file cannot be written.
        try FileManager.default.createDirectory(at: file(box, ThemeFile.fromDevice), withIntermediateDirectories: true)
        try Data().write(to: file(box, ThemeFile.fromDevice).appendingPathComponent("x"))
        model.changeTheme(ThemeOptions(background: .black))
        #expect(seen.colors.last?.page.hex == "#000000", "it still shows")
        #expect(model.notice != nil && !seen.log.isEmpty)
    }

    // MARK: Name and picture, which an install from the Mac brings

    @Test func aNameWaitsForTheMac() throws {
        let box = try Sandbox(), seen = Seen()
        try macSends(ThemeOptions(), box)
        let model = model(box, seen)
        #expect(!model.theme.waitsForName)
        model.changeTheme(ThemeOptions(name: AppName("Kids")))
        #expect(model.theme.waitsForName && seen.saved == 1, "and the app's status file says so")
        #expect(try ThemeFile.decode(Data(contentsOf: file(box, ThemeFile.fromDevice))).options.name == AppName("Kids"))
        seen.installed = InstalledLook(name: "Kids")
        #expect(!self.model(box, seen).theme.waitsForName, "after the install")
    }

    @Test func aPictureWaitsForTheMacAndIsThenOffered() async throws {
        let box = try Sandbox(), seen = Seen(), png = Data("picture".utf8), icon = ThemePicture.icon(png)
        guard case .picture(let digest) = icon else { return }
        try macSends(ThemeOptions(), box)
        let model = model(box, seen)
        model.usePicture(png)
        await model.iconChange?.value
        #expect(try Data(contentsOf: file(box, ThemeFile.devicePicture)) == png)
        #expect(model.theme.device.icon == icon && model.theme.waitsForPicture && model.theme.newIcon == nil && seen.icon == .standard)
        #expect(model.theme.pictures[digest] == file(box, ThemeFile.devicePicture))

        seen.installed = InstalledLook(name: "NX2Apple", picture: digest)
        let next = self.model(box, seen)
        #expect(!next.theme.waitsForPicture && next.theme.newIcon == icon)
        next.useNewIcon()
        await next.iconChange?.value
        #expect(seen.icon == icon && next.theme.newIcon == nil)
    }

    /// The Mac keeps only its latest picture, so this one must not depend on it any more.
    @Test func theMacsPictureChosenHereIsKeptHere() throws {
        let box = try Sandbox(), seen = Seen(), png = Data("the Mac's".utf8), icon = ThemePicture.icon(png), built = file(box, "built.png")
        guard case .picture(let digest) = icon else { return }
        try png.write(to: built)
        try macSends(ThemeOptions(icon: icon), box)
        seen.installed = InstalledLook(name: "NX2Apple", picture: digest, pictureFile: built)
        let model = model(box, seen)
        #expect(!FileManager.default.fileExists(atPath: file(box, ThemeFile.devicePicture).path), "it is still the Mac's")
        model.changeTheme(ThemeOptions(icon: icon))
        #expect(try Data(contentsOf: file(box, ThemeFile.devicePicture)) == png)
        #expect(model.theme.device.icon == icon)
    }

    @Test func aPictureThatCannotBeSavedIsNotChosen() throws {
        let box = try Sandbox(), seen = Seen(), model = model(box, seen)
        try FileManager.default.createDirectory(at: file(box, ThemeFile.devicePicture), withIntermediateDirectories: true)
        try Data().write(to: file(box, ThemeFile.devicePicture).appendingPathComponent("x"))
        model.usePicture(Data("picture".utf8))
        #expect(model.theme.device.icon == nil && model.notice != nil)
    }

    @Test func theInstalledLookIsReadFromTheApp() {
        #expect(InstalledLook(info: [:]) == .standard)
        let icons: [String: Any] = ["CFBundleAlternateIcons": ["DPad": [:], "Picture-0123456789abcdef": [:]] as [String: Any]]
        #expect(InstalledLook(info: ["CFBundleDisplayName": "Kids", "CFBundleIcons": icons]) == InstalledLook(name: "Kids", picture: "0123456789abcdef"))
        #expect(InstalledLook(info: ["CFBundleIcons~ipad": icons]).picture == "0123456789abcdef", "an iPad's own list")
    }

    /// What the Mac reads before a quick install (frontend/Sources/NXCore/ShellHotInstall.swift).
    @Test func theStatusFileTellsTheMacHowTheAppLooks() throws {
        let box = try Sandbox(), documents = box.appData.deletingLastPathComponent()
        func beacon() throws -> ShellHostBeacon {
            ShellHostBeacon.write(to: documents)
            return try JSONDecoder().decode(ShellHostBeacon.self, from: Data(contentsOf: documents.appendingPathComponent(ShellHostBeacon.fileName)))
        }
        var now = try beacon()
        #expect(now.name == InstalledLook(info: Bundle.main.infoDictionary ?? [:]).name && now.picture == nil && now.ownLook == false && now.macLook == nil)
        try Data("abc".utf8).write(to: file(box, ThemeFile.fromMac))
        try ThemeFile.encode(ThemeOptions(accent: .palette(.ice))).write(to: file(box, ThemeFile.fromDevice))
        now = try beacon()
        #expect(now.macLook == "ba7816bf8f01cfea" && now.ownLook == false, "colors need no install")
        for own in [ThemeOptions(icon: .builtIn("DPad")), ThemeOptions(name: AppName("Kids"))] {
            try ThemeFile.encode(own).write(to: file(box, ThemeFile.fromDevice))
            #expect(try beacon().ownLook == true)
        }
        try Data("{".utf8).write(to: file(box, ThemeFile.fromDevice))
        #expect(try beacon().ownLook == true, "a damaged file is for the Mac to ask about")
    }
}
