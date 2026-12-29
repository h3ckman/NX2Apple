import Foundation

/// The file one side writes and the other reads (Schemas/theme.schema.json). Each file has one writer, so they cannot overwrite each other.
public enum ThemeFile {
    /// Written by the Mac into the iPhone app's Documents.
    public static let fromMac = ".theme-from-mac.json"
    /// Written by the iPhone app, only what was customized there.
    public static let fromDevice = ".theme-from-device.json"
    /// The picture chosen on the iPhone, a 1024 x 1024 PNG.
    public static let devicePicture = ".theme-picture.png"
    public static let version = 1

    public enum ReadError: Error, Equatable {
        /// Not JSON, or without a usable version.
        case damaged
        /// Written by a newer app whose format this one cannot read.
        case laterVersion(Int)
    }

    public struct Reading: Equatable, Sendable {
        public let options: ThemeOptions
        /// The options that were in the file but made no sense to this app, for the log. They count as not customized.
        public let unreadable: [String]
    }

    public static func encode(_ options: ThemeOptions) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Document(options: options))
    }

    public static func decode(_ data: Data) throws -> Reading {
        guard let version = try? JSONDecoder().decode(Version.self, from: data).version, version >= 1 else { throw ReadError.damaged }
        guard version <= Self.version else { throw ReadError.laterVersion(version) }
        guard let document = try? JSONDecoder().decode(Document.self, from: data) else { throw ReadError.damaged }
        return Reading(options: document.options, unreadable: document.unreadable)
    }

    private struct Version: Decodable { let version: Int }

    private struct Document: Codable {
        enum Key: String, CodingKey { case version, accent, background, icon, name }
        var options: ThemeOptions
        var unreadable: [String] = []

        init(options: ThemeOptions) { self.options = options }

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: Key.self)
            var unreadable: [String] = []
            func read<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
                guard box.contains(key) else { return nil }
                do { return try box.decode(type, forKey: key) } catch { unreadable.append(key.rawValue); return nil }
            }
            options = ThemeOptions(accent: read(ThemeAccent.self, .accent), background: read(ThemeBackground.self, .background),
                                   icon: read(ThemeIcon.self, .icon), name: read(AppName.self, .name))
            self.unreadable = unreadable
        }

        func encode(to encoder: Encoder) throws {
            var box = encoder.container(keyedBy: Key.self)
            try box.encode(ThemeFile.version, forKey: .version)
            try box.encodeIfPresent(options.accent, forKey: .accent)
            try box.encodeIfPresent(options.background, forKey: .background)
            try box.encodeIfPresent(options.icon, forKey: .icon)
            try box.encodeIfPresent(options.name, forKey: .name)
        }
    }
}

extension ThemeAccent: Codable {
    private enum Key: String, CodingKey { case palette, custom }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        if box.contains(.palette) { self = .palette(try box.decode(ThemePalette.self, forKey: .palette)) }
        else { self = .custom(try box.decode(ThemeColor.self, forKey: .custom)) }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        switch self {
        case .palette(let palette): try box.encode(palette, forKey: .palette)
        case .custom(let color): try box.encode(color, forKey: .custom)
        }
    }
}

extension ThemeIcon: Codable {
    private enum Key: String, CodingKey { case builtIn, picture }

    /// The names become file and icon names, so only plain letters and digits pass.
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        let key: Key = box.contains(.builtIn) ? .builtIn : .picture
        let name = try box.decode(String.self, forKey: key)
        guard name.range(of: key == .builtIn ? "^[A-Za-z][A-Za-z0-9]*$" : "^[0-9a-f]{16}$", options: .regularExpression) != nil else {
            throw DecodingError.dataCorruptedError(forKey: key, in: box, debugDescription: "expected an icon's name, found \(name)")
        }
        self = key == .builtIn ? .builtIn(name) : .picture(name)
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        switch self {
        case .builtIn(let name): try box.encode(name, forKey: .builtIn)
        case .picture(let name): try box.encode(name, forKey: .picture)
        }
    }
}

extension AppName: Codable {
    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer(), text = try box.decode(String.self)
        guard let name = AppName(text) else { throw DecodingError.dataCorruptedError(in: box, debugDescription: "expected 1 to \(Self.longest) characters on one line") }
        self = name
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(text)
    }
}
