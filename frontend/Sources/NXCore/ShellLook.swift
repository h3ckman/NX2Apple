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

    /// The iPhone's own choices cannot be read.
    package struct LookProblem: LocalizedError {
        package var errorDescription: String?
    }

    /// The Mac's own picture is gone, which no answer about the iPhone changes.
    private struct MacPictureMissing: LocalizedError {
        var errorDescription: String?
    }

    /// The look for this device, its own choices first. nil: this installer changes no look. Throws an error the player can read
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

    /// Makes the project again when another app on the device has other choices than the one it was made for. Returns what went wrong.
    func takeLook(ofApp bundleID: String, env: inout [String: String]) -> String? {
        do {
            guard let own = try wantedLook(bundleID: bundleID), own.look != ShellHotInstall.projectLook(root: root) else { return nil }
            env["DM_SHELL_PICTURE"] = nil
            env.merge(own.environment) { $1 }
            let made = makeProjectAgain(env)
            guard made.status == 0 else {
                return fmt("shell.projectFailed", ShellInstall.scriptFailure(made.output) ?? fmt("msg.exitCode", made.status))
            }
            ShellHotInstall.writeProjectStamp(root: root, resources: resources, repo: repo, look: own.look)
            return nil
        } catch { return error.localizedDescription }
    }

    func makeProjectAgain(_ env: [String: String]) -> ToolResult {
        let made = run(ShellInstall.projectCommand(package: env["DM_SHELL_PACKAGE"] ?? (repo + "/frontend-ios")), env: env,
                       label: t("shell.projectStage"), step: { _ in nil })
        if made.status == 0 { ShellInstall.refreshProjectLinks(root: root, resources: resources, repo: repo) }
        return made
    }

    private func macLook(_ source: ShellLookSource) throws -> WantedLook {
        let look = try source.resolve(nil)
        guard let picture = look.picture else { return WantedLook(look: look) }
        guard let file = source.macPicture(picture) else { throw MacPictureMissing(errorDescription: t("shell.look.pictureMissing")) }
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
        if lacksApp(bundleID: bundleID) { return [] }
        throw LookProblem(errorDescription: listed.lastError ?? fmt("msg.exitCode", listed.status))
    }

    /// Whether the device answers and does not have the app.
    package func lacksApp(bundleID: String) -> Bool {
        let json = NSTemporaryDirectory() + "nspb-look-\(UUID().uuidString.prefix(8)).json"
        defer { try? FileManager.default.removeItem(atPath: json) }
        let apps = run([xcrun, "devicectl"] + InstalledApps.listArguments(device: device, json: json), env: nil, label: "theme", step: { _ in nil })
        guard apps.status == 0, let installed = InstalledApps.parse(FileManager.default.contents(atPath: json) ?? Data()) else { return false }
        return !installed.contains { $0.bundle == bundleID }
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

    /// What this Mac last gave the app on one device. The app writes its status only while it runs, so as long as that still says what
    /// it said then (`status`), this is the newer of the two.
    private struct Given: Codable {
        var status: ShellHotInstall.HostBeacon?
        var look: ShellLook?
        /// The digest of the theme file, as `HostBeacon.macLook`.
        var macLook: String?
    }

    private var givenFile: String { root + "/.given-looks.json" }
    private var givenLooks: [String: Given] {
        FileManager.default.contents(atPath: givenFile).flatMap { try? JSONDecoder().decode([String: Given].self, from: $0) } ?? [:]
    }

    /// What the app has now: its status, or what it was given since it wrote that.
    private func current(_ status: ShellHotInstall.HostBeacon) -> ShellHotInstall.HostBeacon {
        guard let given = givenLooks[device + "/" + status.bundleID], given.status == status else { return status }
        var now = status
        if let look = given.look { now.name = look.name; now.picture = look.picture }
        now.macLook = given.macLook
        return now
    }

    private func remember(bundleID: String, status: ShellHotInstall.HostBeacon?, installed: ShellLook?, sent: String?) {
        let key = device + "/" + bundleID, now = status.map(current)
        var all = givenLooks
        let before = all[key]?.status == status ? all[key] : nil
        all[key] = Given(status: status, look: installed ?? before?.look ?? now?.name.map { ShellLook(name: $0, picture: now?.picture) },
                         macLook: sent ?? before?.macLook ?? now?.macLook)
        do { try JSONEncoder().encode(all).write(to: URL(fileURLWithPath: givenFile), options: .atomic) } catch {
            log("theme: \(givenFile): \(error.localizedDescription)\n")
        }
    }

    /// Whether the app on the device already has the name and picture it should have. A quick install sends no app, so it could not bring them.
    func hasWantedLook(_ status: ShellHotInstall.HostBeacon) -> Bool {
        guard let source = look else { return true }
        let now = current(status)
        do {
            let wanted = now.ownLook == true ? try deviceLook(source, bundleID: now.bundleID).look : try source.resolve(nil)
            if wanted == ShellLook(name: now.name ?? "", picture: now.picture) { return true }
            log("hot-install: the app's name or picture has changed, using full app build\n")
        } catch {
            log("hot-install: the choices on \(deviceName) could not be read (\(error.localizedDescription)), using full app build\n")
        }
        return false
    }

    /// The name and picture of the app on the device. nil: it is too old to say, was never opened, or cannot be asked.
    package func installedLook(bundleID: String) -> ShellLook? {
        guard let now = status(bundleID: bundleID).map(current), now.glueVersion == ShellHotInstall.glueVersion, let name = now.name else { return nil }
        return ShellLook(name: name, picture: now.picture)
    }

    private func status(bundleID: String) -> ShellHotInstall.HostBeacon? {
        do {
            return try JSONDecoder().decode(ShellHotInstall.HostBeacon.self, from: fetch((ShellHotInstall.beaconRemotePath as NSString).lastPathComponent, bundleID: bundleID))
        } catch {
            log("theme: the app on \(deviceName) does not say how it looks: \(error.localizedDescription)\n")
            return nil
        }
    }

    /// Gives the installed app the Mac's look, which it shows when it next opens. Returns a note when that failed, which costs no install.
    /// `beacon` is what the app says it has, when it was asked. `installed`: this Mac has just installed the app its project makes.
    package func sendLook(bundleID: String, beacon: ShellHotInstall.HostBeacon? = nil, installed: Bool = false) -> [String] {
        guard let source = look else { return [] }
        let digest = ShellLook.digest(source.macFile)
        if let has = beacon.map(current), has.macLook == digest || (has.macLook == nil && !source.isCustomized) { return [] }
        let sent = sendFile(source, bundleID: bundleID)
        if sent || installed {
            remember(bundleID: bundleID, status: beacon ?? status(bundleID: bundleID),
                     installed: installed ? ShellHotInstall.projectLook(root: root) : nil, sent: sent ? digest : nil)
        }
        return sent ? [] : [fmt("shell.look.notSent", deviceName)]
    }

    private func sendFile(_ source: ShellLookSource, bundleID: String) -> Bool {
        let copy = NSTemporaryDirectory() + "nspb-look-\(UUID().uuidString.prefix(8)).json"
        defer { try? FileManager.default.removeItem(atPath: copy) }
        do { try source.macFile.write(to: URL(fileURLWithPath: copy)) } catch {
            log("theme: \(copy): \(error.localizedDescription)\n")
            return false
        }
        let command = AmiiboDeviceSync.copyFileCommand(device: device, bundleID: bundleID, sourcePath: copy, destinationPath: "Documents/" + source.macFileName)
        return run([xcrun, "devicectl"] + command, env: nil, label: "theme", step: { _ in nil }).status == 0
    }
}
