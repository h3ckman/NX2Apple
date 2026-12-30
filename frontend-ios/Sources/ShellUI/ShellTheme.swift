import Foundation
import LauncherTheme

/// The name and the player's own picture this app was installed with. Only an install from the Mac changes them.
public struct InstalledLook: Equatable, Sendable {
    public static let standard = InstalledLook(name: AppName.standard.text)

    public var name: String
    /// The first 16 hexadecimal digits of the picture's SHA-256 (`ThemeIcon.picture`).
    public var picture: String?
    /// A small copy of the picture, for this app's settings.
    public var pictureFile: URL?

    public init(name: String, picture: String? = nil, pictureFile: URL? = nil) {
        self.name = name
        self.picture = picture
        self.pictureFile = pictureFile
    }

    /// Reads an app's Info.plist. An iPad has its own list of icons there.
    public init(info: [String: Any]) {
        let lists = ["CFBundleIcons", "CFBundleIcons~ipad"].compactMap { (info[$0] as? [String: Any])?["CFBundleAlternateIcons"] as? [String: Any] }
        let pictures = lists.flatMap(\.keys).sorted().compactMap { name -> String? in
            if case .picture(let digest) = ThemeIcon(systemName: name) { digest } else { nil }
        }
        self.init(name: info["CFBundleDisplayName"] as? String ?? AppName.standard.text, picture: pictures.first)
    }

    public init(bundle: Bundle) {
        self.init(info: bundle.infoDictionary ?? [:])
        pictureFile = picture.flatMap { bundle.url(forResource: ThemeIcon.picture($0).systemName, withExtension: "png", subdirectory: "Look") }
    }
}

/// The app's theme: what the Mac chose and what was chosen here.
public struct ShellTheme: Equatable, Sendable {
    /// What the Mac chose. nil: no Mac has sent a theme to this app.
    public var mac: ThemeOptions?
    /// Only what was chosen on this device.
    public var device: ThemeOptions
    /// The icon on the Home Screen now. iOS keeps it, and it changes only after a tap here.
    public var shownIcon: ThemeIcon
    public var installed: InstalledLook
    /// The files of the pictures this app can show, by their digest.
    public var pictures: [String: URL]

    public init(mac: ThemeOptions? = nil, device: ThemeOptions = ThemeOptions(), shownIcon: ThemeIcon = .standard,
                installed: InstalledLook = .standard, pictures: [String: URL] = [:]) {
        self.mac = mac
        self.device = device
        self.shownIcon = shownIcon
        self.installed = installed
        self.pictures = pictures
    }

    public var resolved: ResolvedTheme { ThemeOptions.resolve(mac: mac ?? ThemeOptions(), device: device) }

    /// iOS lets no app change its name or add an icon, so both need an install from the Mac, and a Mac that has sent its theme.
    public var macCanInstall: Bool { mac != nil }
    public var waitsForName: Bool { macCanInstall && resolved.name.text != installed.name }
    public var waitsForPicture: Bool {
        if case .picture(let digest) = resolved.icon { digest != installed.picture } else { false }
    }

    /// The chosen icon while another one is still on the Home Screen. nil when it is there, or this app does not have it.
    public var newIcon: ThemeIcon? { resolved.icon != shownIcon && has(resolved.icon) ? resolved.icon : nil }

    private func has(_ icon: ThemeIcon) -> Bool {
        switch icon {
        case .builtIn: BuiltInIcon(icon) != nil
        case .picture(let digest): digest == installed.picture
        }
    }

    /// Recolors every open view.
    @MainActor public func show() { LiveTheme.shared.colors = resolved.colors }
}
