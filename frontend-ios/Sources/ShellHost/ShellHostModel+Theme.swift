import Foundation
import LauncherTheme
import ShellUI
#if canImport(UIKit)
import UIKit
#endif

/// The theme files in the app's Documents. The Mac writes one and this app the other, so neither overwrites the other's choices.
extension ShellHostModel {
    private var documents: URL { config.appDataRoot.deletingLastPathComponent() }

    /// Reads both files and shows their colors. A file that cannot be read leaves that side's choices as they were.
    func loadTheme() {
        let before = theme.mac
        theme = ShellTheme(mac: readTheme(ThemeFile.fromMac, keeping: theme.mac),
                           device: readTheme(ThemeFile.fromDevice, keeping: theme.device) ?? ThemeOptions(),
                           shownIcon: config.shownIcon(), installed: config.installedLook())
        findPictures()
        if let before, theme.mac != before { config.lookSaved() }
        config.applyTheme(theme.resolved.colors)
        if case .builtIn = theme.resolved.icon, BuiltInIcon(theme.resolved.icon) == nil {
            config.logLine("theme: this app has no icon \(theme.resolved.icon), so it keeps \(theme.shownIcon)")
        }
    }

    /// Shows this device's choices at once and saves them. The Home Screen icon changes only when the icon was what the player chose.
    public func changeTheme(_ device: ThemeOptions) {
        let choseIcon = device.icon != theme.device.icon
        if choseIcon, let icon = device.icon, !keepPicture(icon) { return }
        theme.device = device
        findPictures()
        config.applyTheme(theme.resolved.colors)
        if choseIcon { useNewIcon() }
        do {
            try ThemeFile.encode(device).write(to: documents.appendingPathComponent(ThemeFile.fromDevice), options: .atomic)
            config.lookSaved()
        } catch {
            config.logLine("theme: \(ThemeFile.fromDevice) could not be written: \(error.localizedDescription)")
            notice = hostText("Your choice could not be saved. It lasts until the app closes.")
        }
    }

    /// Chooses the player's own picture (`ThemePicture.png`). The Mac fetches the file and builds it into the app at its next install.
    public func usePicture(_ png: Data) {
        guard savePicture({ png }) else { return }
        var device = theme.device
        device.icon = ThemePicture.icon(png)
        changeTheme(device)
    }

    /// The Mac keeps only its latest picture, so one of its pictures chosen here is kept as this app's own.
    private func keepPicture(_ icon: ThemeIcon) -> Bool {
        guard case .picture(let digest) = icon, digest == theme.installed.picture, let file = theme.installed.pictureFile else { return true }
        return savePicture { try Data(contentsOf: file) }
    }

    private func savePicture(_ png: () throws -> Data) -> Bool {
        do {
            try png().write(to: documents.appendingPathComponent(ThemeFile.devicePicture), options: .atomic)
            return true
        } catch {
            config.logLine("theme: \(ThemeFile.devicePicture) could not be written: \(error.localizedDescription)")
            notice = hostText("The picture could not be saved. Free up some space and try again.")
            return false
        }
    }

    /// The picture in this app, and the one chosen here that still waits for the Mac.
    private func findPictures() {
        theme.pictures = [:]
        if case .picture(let digest) = theme.device.icon {
            let file = documents.appendingPathComponent(ThemeFile.devicePicture)
            if FileManager.default.fileExists(atPath: file.path) { theme.pictures[digest] = file }
        }
        if let digest = theme.installed.picture, let file = theme.installed.pictureFile { theme.pictures[digest] = file }
    }

    /// Puts the chosen icon on the Home Screen.
    public func useNewIcon() {
        guard let icon = theme.newIcon else { return }
        theme.shownIcon = icon
        iconChange = Task { [weak self, config] in
            var failure: (any Error)?
            do { try await config.showIcon(icon) } catch { failure = error }
            guard let self else { return }
            self.theme.shownIcon = config.shownIcon()
            if let failure {
                config.logLine("theme: iOS did not switch to the icon \(icon): \(failure.localizedDescription)")
                self.notice = hostText("The icon could not be changed. Try again.")
            }
        }
    }

    /// nil: there is no such file.
    private func readTheme(_ name: String, keeping current: ThemeOptions?) -> ThemeOptions? {
        let file = documents.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        do {
            let reading = try ThemeFile.decode(Data(contentsOf: file))
            for option in reading.unreadable { config.logLine("theme: \(name): this app does not know the value of \(option)") }
            return reading.options
        } catch ThemeFile.ReadError.damaged {
            config.logLine("theme: \(name) is damaged, expected JSON with a version")
        } catch ThemeFile.ReadError.laterVersion(let version) {
            config.logLine("theme: \(name) has version \(version), this app reads up to \(ThemeFile.version)")
        } catch {
            config.logLine("theme: \(name) could not be read: \(error.localizedDescription)")
        }
        return current
    }
}

extension ShellHostConfig {
    @MainActor public static func systemShownIcon() -> ThemeIcon {
        #if canImport(UIKit)
        return UIApplication.shared.alternateIconName.map(ThemeIcon.init(systemName:)) ?? .standard
        #else
        return .standard
        #endif
    }

    @MainActor public static func systemShowIcon(_ icon: ThemeIcon) async throws {
        #if canImport(UIKit)
        try await UIApplication.shared.setAlternateIconName(icon == .standard ? nil : icon.systemName)
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }
}
