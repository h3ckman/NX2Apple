import Foundation
@preconcurrency import NXCore

/// "Apply to iPhone" (Settings > Appearance). Colors and a built-in icon are a file for the app. A new name or picture needs the app
/// installed again, which is what renewing its signature does.
extension BuildStore {
    /// The installer as far as the look goes, for a device and a shared app that need not be the Build form's.
    func lookInstaller(root: String, device: String) -> ShellInstaller {
        var installer = makeInstaller()
        installer.root = root
        installer.device = device
        installer.deviceName = devices.deviceName(device)
        let cancel = installCancel
        installer.look = theme?.source(deviceName: installer.deviceName, isCancelled: { cancel.value })
        return installer
    }

    package func applyLook() {
        guard let theme, !running else { return }
        let device = devices.installDevice, root = shellRoot, library = ShellLibrary.load(root: root)
        guard !device.isEmpty else { theme.applying = .failed(t("appearance.apply.noDevice")); return }
        guard !library.games.isEmpty else { theme.applying = .failed(t("appearance.apply.noGames")); return }
        let name = devices.deviceName(device)
        buildingGame = false; runningTarget = BuildTarget.ios
        beginOperation(.installing, game: nil, titleID: nil, destination: .device(name))
        stopping = false; stoppedByPlayer = false; installCancel.set(false); installPhaseActive = true
        failure = nil; done = false; doneNote = ""
        theme.applying = .running
        running = true
        let applied = theme.options

        func end(_ result: ThemeStore.Applying) {
            installPhaseActive = false; stopping = false; running = false
            // A choice made meanwhile is not on the iPhone yet
            if case .done = result, theme.options != applied { theme.applying = .idle } else { theme.applying = result }
        }
        let installer = lookInstaller(root: root, device: device), noApp = t("appearance.apply.noGames")
        DispatchQueue.global(qos: .userInitiated).async {
            let bundle = library.bundleID
            let compared = Result { () throws -> (problem: String?, wanted: ShellInstaller.WantedLook?, same: Bool) in
                let wanted = try installer.wantedLook(bundleID: bundle), notSent = installer.sendLook(bundleID: bundle)
                guard notSent.isEmpty else {
                    return (installer.lacksApp(bundleID: bundle) ? noApp : notSent.joined(separator: "\n"), wanted, false)
                }
                return (nil, wanted, installer.installedLook(bundleID: bundle) == wanted?.look)
            }
            hop {
                if self.stopping { return end(.failed(self.t("msg.stopped"))) }
                switch compared {
                case .failure(let error): end(.failed(error.localizedDescription))
                case .success((let problem?, _, _)): end(.failed(problem))
                case .success((_, _, same: true)): end(.done(String(format: self.t("appearance.apply.sent"), name)))
                case .success((_, let wanted, _)):
                    self.resignOnDevice(app: ShellInstall.appPath(root: root), device: device, look: wanted) {
                        end(self.installedOn == device ? .done(String(format: self.t("appearance.apply.installed"), name)) : .failed(self.doneNote))
                    }
                }
            }
        }
    }
}
