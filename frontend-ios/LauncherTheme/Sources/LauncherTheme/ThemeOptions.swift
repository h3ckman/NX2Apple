import Foundation

/// The iPhone app's icon: one of the built-in ones, or the player's own picture.
public enum ThemeIcon: Hashable, Sendable {
    /// The name iOS knows it by.
    case builtIn(String)
    /// The first 16 hexadecimal digits of the picture's SHA-256. A new picture has a new name, so iOS never shows the old one.
    case picture(String)

    public static let standard = ThemeIcon.builtIn("AppIcon")
}

/// The name under the iPhone app's icon: 1 to 30 characters on one line.
public struct AppName: Hashable, Sendable {
    public static let longest = 30
    public static let standard = AppName(checked: "NX2Apple")

    public let text: String

    /// Spaces at the ends are dropped. nil when nothing is left, or the name is too long or has a line break or control character.
    public init?(_ typed: String) {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only the Cc control characters: the Cf ones hold emoji such as families together.
        guard !text.isEmpty, text.count <= Self.longest,
              !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0) }) else { return nil }
        self.text = text
    }

    private init(checked text: String) { self.text = text }
}

/// One side's own choices. nil: never customized there, or given back with "Use the Mac's setting".
public struct ThemeOptions: Hashable, Sendable {
    public var accent: ThemeAccent?
    public var background: ThemeBackground?
    public var icon: ThemeIcon?
    public var name: AppName?

    public init(accent: ThemeAccent? = nil, background: ThemeBackground? = nil, icon: ThemeIcon? = nil, name: AppName? = nil) {
        (self.accent, self.background, self.icon, self.name) = (accent, background, icon, name)
    }

    /// What the iPhone app looks like: its own choice where it has one, else the Mac's, else the standard look. Each option on its own.
    public static func resolve(mac: ThemeOptions, device: ThemeOptions) -> ResolvedTheme {
        ResolvedTheme(accent: device.accent ?? mac.accent ?? .standard, background: device.background ?? mac.background ?? .standard,
                      icon: device.icon ?? mac.icon ?? .standard, name: device.name ?? mac.name ?? .standard)
    }
}

public struct ResolvedTheme: Hashable, Sendable {
    public let accent: ThemeAccent
    public let background: ThemeBackground
    public let icon: ThemeIcon
    public let name: AppName

    public init(accent: ThemeAccent, background: ThemeBackground, icon: ThemeIcon, name: AppName) {
        (self.accent, self.background, self.icon, self.name) = (accent, background, icon, name)
    }

    public var colors: ThemeColors { ThemeColors(accent: accent, background: background) }
}
