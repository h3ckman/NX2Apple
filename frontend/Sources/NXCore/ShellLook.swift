import Foundation

/// What only an install can change in the iPhone app: its name, and the player's own picture as one more icon it can switch to.
package struct ShellLook: Codable, Equatable, Sendable {
    package static let standard = ShellLook(name: "NX2Apple")

    package var name: String
    /// The picture's `digest`. nil: the app has only the built-in icons.
    package var picture: String?

    package init(name: String, picture: String? = nil) { self.name = name; self.picture = picture }

    /// The first 16 hexadecimal digits of the SHA-256, which name a picture (build_shell.sh, LauncherTheme's `ThemeIcon`) and tell two theme files apart.
    package static func digest(_ data: Data) -> String { String(AmiiboNTAG215.sha256Hex(data).prefix(16)) }
}

/// What to do when the iPhone's own choices cannot be read. They are never replaced without asking.
package enum ShellLookDecision: Sendable { case tryAgain, useMac, stop }

/// How the iPhone app should look and who decides it. NXCore does not know the theme's own types (frontend-ios/LauncherTheme), so
/// whoever makes this gives it plain values.
package struct ShellLookSource {
    /// The files in the app's Documents: the Mac writes the first, the app the other two.
    package var macFileName, deviceFileName, devicePictureName: String
    /// What the first one should hold.
    package var macFile: Data
    /// false: the Mac has the standard look, which an iPhone that never got another one need not be told.
    package var isCustomized: Bool
    /// Where the Mac keeps the picture of this digest. nil: it has none.
    package var macPicture: (String) -> String?
    /// The name and picture for an iPhone with this file of its own, nil for one without. Throws for a file that cannot be read.
    package var resolve: (Data?) throws -> ShellLook
    /// Told what the iPhone's file held whenever it was asked for, nil when it has none.
    package var deviceRead: (Data?) -> Void
    /// Asked on the install's queue, with the reason.
    package var decide: (String) -> ShellLookDecision

    package init(macFileName: String, deviceFileName: String, devicePictureName: String, macFile: Data, isCustomized: Bool,
                 macPicture: @escaping (String) -> String?, resolve: @escaping (Data?) throws -> ShellLook,
                 deviceRead: @escaping (Data?) -> Void,
                 decide: @escaping (String) -> ShellLookDecision) {
        self.macFileName = macFileName; self.deviceFileName = deviceFileName; self.devicePictureName = devicePictureName
        self.macFile = macFile; self.isCustomized = isCustomized
        self.macPicture = macPicture; self.resolve = resolve; self.deviceRead = deviceRead; self.decide = decide
    }
}

extension ShellInstaller {
    /// A look with its picture on this Mac, as build_shell.sh takes it.
    package struct WantedLook {
        package var look: ShellLook
        package var pictureFile: String?

        package var environment: [String: String] {
            var env = ["DM_SHELL_NAME": look.name]
            if let pictureFile { env["DM_SHELL_PICTURE"] = pictureFile }
            return env
        }
    }

    package struct LookProblem: LocalizedError {
        package var errorDescription: String?
    }

    /// The look for this device, its own choices first. nil: this installer changes no look. Throws a `LookProblem` the player can read
    /// when they stop, or when the Mac's own picture is gone. `bundleID` is the app's on the device, nil for an export, which gets the Mac's look.
    package func wantedLook(bundleID: String?) throws -> WantedLook? {
        guard let source = look else { return nil }
        guard let bundleID else { return try macLook(source) }
        while true {
            do { return try deviceLook(source, bundleID: bundleID) } catch let problem as LookProblem {
                let why = problem.localizedDescription
                log("theme: the choices on \(deviceName) could not be read: \(why)\n")
                switch source.decide(why) {
                case .tryAgain: continue
                case .useMac: return try macLook(source)
                case .stop: throw LookProblem(errorDescription: t("msg.stopped"))
                }
            }
        }
    }

    private func macLook(_ source: ShellLookSource) throws -> WantedLook {
        let look = try source.resolve(nil)
        guard let picture = look.picture else { return WantedLook(look: look) }
        guard let file = source.macPicture(picture) else { throw LookProblem(errorDescription: t("shell.look.pictureMissing")) }
        return WantedLook(look: look, pictureFile: file)
    }

    private func deviceLook(_ source: ShellLookSource, bundleID: String) throws -> WantedLook {
        let names = try documents(bundleID: bundleID)
        let own = names.contains(source.deviceFileName) ? try fetch(source.deviceFileName, bundleID: bundleID) : nil
        source.deviceRead(own)
        guard own != nil else { return try macLook(source) }
        let damaged = LookProblem(errorDescription: t("shell.look.damaged"))
        let look: ShellLook
        do { look = try source.resolve(own) } catch {
            log("theme: \(source.deviceFileName): \(error)\n")
            throw damaged
        }
        guard let picture = look.picture else { return WantedLook(look: look) }
        if let file = source.macPicture(picture) { return WantedLook(look: look, pictureFile: file) }
        let file = root + "/pictures/\(picture).png"
        if FileManager.default.contents(atPath: file).map(ShellLook.digest) != picture {
            guard names.contains(source.devicePictureName) else { throw damaged }
            let data = try fetch(source.devicePictureName, bundleID: bundleID)
            guard ShellLook.digest(data) == picture else { throw damaged }
            try FileManager.default.createDirectory(atPath: root + "/pictures", withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: file), options: .atomic)
        }
        return WantedLook(look: look, pictureFile: file)
    }

    /// The names at the top of the app's Documents, empty when the app is not on the device. A failed copy does not say whether the
    /// file is missing or the device is locked, the listing does.
    private func documents(bundleID: String) throws -> Set<String> {
        let json = NSTemporaryDirectory() + "nspb-look-\(UUID().uuidString.prefix(8)).json"
        defer { try? FileManager.default.removeItem(atPath: json) }
        let listed = run([xcrun, "devicectl", "device", "info", "files", "--device", device, "--domain-type", "appDataContainer",
                          "--domain-identifier", bundleID, "--subdirectory", "Documents", "--no-recurse", "--json-output", json],
                         env: nil, label: "theme", step: { _ in nil })
        if listed.status == 0 { return Set(ShellInstall.parseListing(FileManager.default.contents(atPath: json)).keys) }
        try? FileManager.default.removeItem(atPath: json)
        let apps = run([xcrun, "devicectl"] + InstalledApps.listArguments(device: device, json: json), env: nil, label: "theme", step: { _ in nil })
        if apps.status == 0, let installed = InstalledApps.parse(FileManager.default.contents(atPath: json) ?? Data()),
           !installed.contains(where: { $0.bundle == bundleID }) { return [] }
        throw LookProblem(errorDescription: listed.lastError ?? fmt("msg.exitCode", listed.status))
    }

    private func fetch(_ name: String, bundleID: String) throws -> Data {
        let copy = NSTemporaryDirectory() + "nspb-look-\(UUID().uuidString.prefix(8))"
        defer { try? FileManager.default.removeItem(atPath: copy) }
        let fetched = run([xcrun, "devicectl", "device", "copy", "from", "--device", device, "--domain-type", "appDataContainer",
                           "--domain-identifier", bundleID, "--source", "Documents/" + name, "--destination", copy],
                          env: nil, label: "theme", step: { _ in nil })
        guard fetched.status == 0, let data = FileManager.default.contents(atPath: copy) else {
            throw LookProblem(errorDescription: fetched.lastError ?? fmt("msg.exitCode", fetched.status))
        }
        return data
    }

    /// Whether the app on the device already has the name and picture it should have. A quick install sends no app, so it could not bring them.
    func hasWantedLook(_ beacon: ShellHotInstall.HostBeacon) -> Bool {
        guard let source = look else { return true }
        do {
            let wanted = beacon.ownLook == true ? try deviceLook(source, bundleID: beacon.bundleID).look : try source.resolve(nil)
            if wanted == ShellLook(name: beacon.name ?? "", picture: beacon.picture) { return true }
            log("hot-install: the app's name or picture has changed, using full app build\n")
        } catch {
            log("hot-install: the choices on \(deviceName) could not be read (\(error.localizedDescription)), using full app build\n")
        }
        return false
    }

    /// The name and picture the app on the device says it has. nil: it is too old to say, or cannot be asked.
    package func installedLook(bundleID: String) -> ShellLook? {
        do {
            let beacon = try JSONDecoder().decode(ShellHotInstall.HostBeacon.self, from: fetch((ShellHotInstall.beaconRemotePath as NSString).lastPathComponent, bundleID: bundleID))
            guard beacon.glueVersion == ShellHotInstall.glueVersion, let name = beacon.name else { return nil }
            return ShellLook(name: name, picture: beacon.picture)
        } catch {
            log("theme: the app on \(deviceName) does not say how it looks: \(error.localizedDescription)\n")
            return nil
        }
    }

    /// Gives the installed app the Mac's look, which it shows when it next opens. Returns a note when that failed, which costs no install.
    /// `beacon` is what the app says it has, when it was asked.
    package func sendLook(bundleID: String, beacon: ShellHotInstall.HostBeacon? = nil) -> [String] {
        guard let source = look else { return [] }
        if let beacon, beacon.macLook == ShellLook.digest(source.macFile) || (beacon.macLook == nil && !source.isCustomized) { return [] }
        let copy = NSTemporaryDirectory() + "nspb-look-\(UUID().uuidString.prefix(8)).json"
        defer { try? FileManager.default.removeItem(atPath: copy) }
        do { try source.macFile.write(to: URL(fileURLWithPath: copy)) } catch {
            log("theme: \(copy): \(error.localizedDescription)\n")
            return [fmt("shell.look.notSent", deviceName)]
        }
        let command = AmiiboDeviceSync.copyFileCommand(device: device, bundleID: bundleID, sourcePath: copy, destinationPath: "Documents/" + source.macFileName)
        let sent = run([xcrun, "devicectl"] + command, env: nil, label: "theme", step: { _ in nil })
        return sent.status == 0 ? [] : [fmt("shell.look.notSent", deviceName)]
    }
}
