import Combine
import Foundation
import LauncherTheme
import NXCore
import os

/// The Mac's own look, kept in the launcher's preferences as the iPhone app's file holds it (ThemeFile). The iPhone app follows it.
@MainActor package final class ThemeStore: ObservableObject {
    package static let key = "theme"
    private static let onDeviceKey = "theme.onDevice"

    /// The iPhone's own choices could not be read, and an install waits for `answer`.
    package struct Question: Equatable {
        package let device, why: String
        package init(device: String, why: String) { self.device = device; self.why = why }
    }

    /// Where "Apply to iPhone" stands (BuildStore+Look.swift).
    package enum Applying: Equatable { case idle, running, done(String), failed(String) }

    @Published package private(set) var options: ThemeOptions
    /// What was customized on the iPhone when its file was last read.
    @Published package private(set) var onDevice: ThemeOptions
    @Published package private(set) var question: Question?
    @Published package internal(set) var applying = Applying.idle
    private var answered: ((ShellLookDecision) -> Void)?
    private let defaults: UserDefaults
    private let pictures: URL
    private static let log = Logger(subsystem: "NX2Apple", category: "theme")

    /// `pictures` is where the iPhone app's own picture is kept.
    package init(defaults: UserDefaults = .standard, pictures: URL? = nil) {
        self.defaults = defaults
        self.pictures = pictures ?? (defaults === UserDefaults.standard
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NX2Apple/theme")
            : FileManager.default.temporaryDirectory.appendingPathComponent("NX2Apple-theme"))
        options = Self.read(defaults, Self.key)
        onDevice = Self.read(defaults, Self.onDeviceKey)
    }

    package var accent: ThemeAccent { options.accent ?? .standard }
    package var background: ThemeBackground { options.background ?? .standard }
    /// The iPhone app's icon.
    package var icon: ThemeIcon { options.icon ?? .standard }
    /// The iPhone app's name.
    package var name: AppName { options.name ?? .standard }

    /// Draws the whole app in this look. Making a store does not, so a second one (a gallery scene) leaves the colors alone.
    package func show() { LiveTheme.shared.colors = ThemeColors(accent: accent, background: background) }

    package func choose(_ accent: ThemeAccent) { update { $0.accent = accent == .standard ? nil : accent } }
    package func choose(_ background: ThemeBackground) { update { $0.background = background == .standard ? nil : background } }
    package func choose(_ icon: ThemeIcon) { update { $0.icon = icon == .standard ? nil : icon } }
    package func choose(_ name: AppName) { update { $0.name = name == .standard ? nil : name } }

    // MARK: The player's own picture

    /// The picture that was last chosen, also while another icon is used.
    package var pictureFile: URL? {
        if case .picture(let digest) = icon { return Self.picture(digest, in: pictures) }
        return kept.first
    }

    private var kept: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: pictures, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.range(of: "^[0-9a-f]{16}\\.png$", options: .regularExpression) != nil }
    }

    nonisolated private static func picture(_ digest: String, in folder: URL) -> URL? {
        let file = folder.appendingPathComponent(digest + ".png")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Makes a photo's middle square the iPhone app's icon and keeps a copy. Throws for a file that is no picture, or cannot be stored.
    package func usePicture(_ photo: Data) throws {
        let png = try ThemePicture.png(from: photo), icon = ThemePicture.icon(png)
        guard case .picture(let digest) = icon else { return }
        let file = pictures.appendingPathComponent(digest + ".png")
        try FileManager.default.createDirectory(at: pictures, withIntermediateDirectories: true)
        try png.write(to: file, options: .atomic)
        choose(icon)
        for old in kept where old.lastPathComponent != file.lastPathComponent { try FileManager.default.removeItem(at: old) }
    }

    // MARK: To the iPhone

    /// The rules of who wins, as an install needs them. `isCancelled` ends a question that would come after Stop.
    package func source(deviceName: String, isCancelled: @escaping @Sendable () -> Bool = { false }) -> ShellLookSource {
        let mac = options, pictures = self.pictures
        return ShellLookSource(
            macFileName: ThemeFile.fromMac, deviceFileName: ThemeFile.fromDevice, devicePictureName: ThemeFile.devicePicture,
            macFile: try! ThemeFile.encode(mac),   // checked names and numbers only, which JSON can always hold
            isCustomized: mac != ThemeOptions(),
            macPicture: { Self.picture($0, in: pictures)?.path },
            resolve: { data in
                let own = try data.map(ThemeFile.decode)
                // Only what goes into the app: an unknown color must not stop an install
                if let bad = own?.unreadable.first(where: { ["icon", "name"].contains($0) }) { throw UnreadableOption(option: bad) }
                let look = ThemeOptions.resolve(mac: mac, device: own?.options ?? ThemeOptions())
                guard case .picture(let digest) = look.icon else { return ShellLook(name: look.name.text) }
                return ShellLook(name: look.name.text, picture: digest)
            },
            deviceRead: { data in
                let read = data.flatMap { try? ThemeFile.decode($0).options } ?? ThemeOptions()
                hop { self.remember(read) }
            },
            decide: { why in self.ask(Question(device: deviceName, why: why), isCancelled: isCancelled) })
    }

    private struct UnreadableOption: Error { let option: String }

    private func remember(_ read: ThemeOptions) {
        guard read != onDevice else { return }
        onDevice = read
        save(read, Self.onDeviceKey)
    }

    /// Shows the question and holds the install's queue until it is answered.
    nonisolated private func ask(_ question: Question, isCancelled: @escaping @Sendable () -> Bool) -> ShellLookDecision {
        final class Answer: @unchecked Sendable { var value = ShellLookDecision.stop }
        let answer = Answer(), given = DispatchSemaphore(value: 0)
        hop {
            guard !isCancelled() else { given.signal(); return }
            self.answered = { answer.value = $0; given.signal() }
            self.question = question
        }
        given.wait()
        return answer.value
    }

    package func answer(_ decision: ShellLookDecision) {
        let answered = self.answered
        self.answered = nil
        question = nil
        answered?(decision)
    }

    private func update(_ change: (inout ThemeOptions) -> Void) {
        var next = options
        change(&next)
        guard next != options else { return }
        options = next
        if applying != .running { applying = .idle }
        show()
        save(next, Self.key)
    }

    private func save(_ options: ThemeOptions, _ key: String) {
        guard options != ThemeOptions() else { return defaults.removeObject(forKey: key) }
        do { defaults.set(try ThemeFile.encode(options), forKey: key) }
        catch { Self.log.error("the look could not be saved: \(String(describing: error), privacy: .public)") }
    }

    private static func read(_ defaults: UserDefaults, _ key: String) -> ThemeOptions {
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
