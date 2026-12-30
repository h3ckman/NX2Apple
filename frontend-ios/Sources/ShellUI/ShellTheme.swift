import LauncherTheme

/// The app's theme: what the Mac chose and what was chosen here.
public struct ShellTheme: Equatable, Sendable {
    /// What the Mac chose. nil: no Mac has sent a theme to this app.
    public var mac: ThemeOptions?
    /// Only what was chosen on this device.
    public var device: ThemeOptions
    /// The icon on the Home Screen now. iOS keeps it, and it changes only after a tap here.
    public var shownIcon: ThemeIcon

    public init(mac: ThemeOptions? = nil, device: ThemeOptions = ThemeOptions(), shownIcon: ThemeIcon = .standard) {
        self.mac = mac
        self.device = device
        self.shownIcon = shownIcon
    }

    public var resolved: ResolvedTheme { ThemeOptions.resolve(mac: mac ?? ThemeOptions(), device: device) }

    /// The chosen icon while another one is still on the Home Screen. nil when it is there, or this app does not have it.
    public var newIcon: BuiltInIcon? { resolved.icon == shownIcon ? nil : BuiltInIcon(resolved.icon) }

    /// Recolors every open view.
    @MainActor public func show() { LiveTheme.shared.colors = resolved.colors }
}
