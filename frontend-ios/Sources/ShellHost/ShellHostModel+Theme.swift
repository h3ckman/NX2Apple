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
        theme = ShellTheme(mac: readTheme(ThemeFile.fromMac, keeping: theme.mac),
                           device: readTheme(ThemeFile.fromDevice, keeping: theme.device) ?? ThemeOptions(),
                           shownIcon: config.shownIcon())
        config.applyTheme(theme.resolved.colors)
        if case .builtIn = theme.resolved.icon, BuiltInIcon(theme.resolved.icon) == nil {
            config.logLine("theme: this app has no icon \(theme.resolved.icon), so it keeps \(theme.shownIcon)")
        }
    }

    /// Shows this device's choices at once and saves them. The Home Screen icon changes only when the icon was what the player chose.
    public func changeTheme(_ device: ThemeOptions) {
        let choseIcon = device.icon != theme.device.icon
        theme.device = device
        config.applyTheme(theme.resolved.colors)
        if choseIcon { useNewIcon() }
        do {
            try ThemeFile.encode(device).write(to: documents.appendingPathComponent(ThemeFile.fromDevice), options: .atomic)
        } catch {
            config.logLine("theme: \(ThemeFile.fromDevice) could not be written: \(error.localizedDescription)")
            notice = hostText("Your choice could not be saved. It lasts until the app closes.")
        }
    }

    /// Puts the chosen icon on the Home Screen.
    public func useNewIcon() {
        guard let icon = theme.newIcon?.icon else { return }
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
        return UIApplication.shared.alternateIconName.map(ThemeIcon.builtIn) ?? .standard
        #else
        return .standard
        #endif
    }

    @MainActor public static func systemShowIcon(_ icon: ThemeIcon) async throws {
        #if canImport(UIKit)
        guard case .builtIn(let name) = icon else { throw CocoaError(.featureUnsupported) }
        try await UIApplication.shared.setAlternateIconName(icon == .standard ? nil : name)
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }
}
