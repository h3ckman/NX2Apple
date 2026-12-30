import Combine
import Foundation
import LauncherTheme
import os

/// The Mac's own look, kept in the launcher's preferences as the iPhone app's file holds it (ThemeFile). The iPhone app follows it.
@MainActor package final class ThemeStore: ObservableObject {
    package static let key = "theme"
    @Published package private(set) var options: ThemeOptions
    private let defaults: UserDefaults
    private static let log = Logger(subsystem: "NX2Apple", category: "theme")

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = Self.read(defaults)
    }

    package var accent: ThemeAccent { options.accent ?? .standard }
    package var background: ThemeBackground { options.background ?? .standard }
    /// The iPhone app's icon.
    package var icon: ThemeIcon { options.icon ?? .standard }

    /// Draws the whole app in this look. Making a store does not, so a second one (a gallery scene) leaves the colors alone.
    package func show() { LiveTheme.shared.colors = ThemeColors(accent: accent, background: background) }

    package func choose(_ accent: ThemeAccent) { update { $0.accent = accent == .standard ? nil : accent } }
    package func choose(_ background: ThemeBackground) { update { $0.background = background == .standard ? nil : background } }
    package func choose(_ icon: ThemeIcon) { update { $0.icon = icon == .standard ? nil : icon } }

    private func update(_ change: (inout ThemeOptions) -> Void) {
        var next = options
        change(&next)
        guard next != options else { return }
        options = next
        show()
        guard next != ThemeOptions() else { return defaults.removeObject(forKey: Self.key) }
        do { defaults.set(try ThemeFile.encode(next), forKey: Self.key) }
        catch { Self.log.error("the look could not be saved: \(String(describing: error), privacy: .public)") }
    }

    private static func read(_ defaults: UserDefaults) -> ThemeOptions {
        guard let data = defaults.data(forKey: key) else { return ThemeOptions() }
        do {
            let reading = try ThemeFile.decode(data)
            if !reading.unreadable.isEmpty { log.error("unreadable in the saved look: \(reading.unreadable.joined(separator: ", "), privacy: .public)") }
            return reading.options
        } catch {
            log.error("the saved look cannot be read, so the standard one shows: \(String(describing: error), privacy: .public)")
            return ThemeOptions()
        }
    }
}
