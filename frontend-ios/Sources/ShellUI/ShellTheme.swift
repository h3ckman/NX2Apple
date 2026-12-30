import LauncherTheme

/// The theme choices of both sides, for the Appearance page.
public struct ShellTheme: Equatable, Sendable {
    /// What the Mac chose. nil: no Mac has sent a theme to this app.
    public var mac: ThemeOptions?
    /// Only what was chosen on this device.
    public var device: ThemeOptions

    public init(mac: ThemeOptions? = nil, device: ThemeOptions = ThemeOptions()) {
        self.mac = mac
        self.device = device
    }

    public var resolved: ResolvedTheme { ThemeOptions.resolve(mac: mac ?? ThemeOptions(), device: device) }

    /// Recolors every open view.
    @MainActor public func show() { LiveTheme.shared.colors = resolved.colors }
}
