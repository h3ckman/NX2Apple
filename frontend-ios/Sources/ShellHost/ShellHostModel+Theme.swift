import Foundation
import LauncherTheme
import ShellUI

/// The theme files in the app's Documents. The Mac writes one and this app the other, so neither overwrites the other's choices.
extension ShellHostModel {
    private var documents: URL { config.appDataRoot.deletingLastPathComponent() }

    /// Reads both files and shows their colors. A file that cannot be read leaves that side's choices as they were.
    func loadTheme() {
        theme = ShellTheme(mac: readTheme(ThemeFile.fromMac, keeping: theme.mac),
                           device: readTheme(ThemeFile.fromDevice, keeping: theme.device) ?? ThemeOptions())
        config.applyTheme(theme.resolved.colors)
    }

    /// Shows this device's choices at once and saves them.
    public func changeTheme(_ device: ThemeOptions) {
        theme.device = device
        config.applyTheme(theme.resolved.colors)
        do {
            try ThemeFile.encode(device).write(to: documents.appendingPathComponent(ThemeFile.fromDevice), options: .atomic)
        } catch {
            config.logLine("theme: \(ThemeFile.fromDevice) could not be written: \(error.localizedDescription)")
            notice = hostText("Your choice could not be saved. It lasts until the app closes.")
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
