import Foundation
import LauncherTheme
import XCTest
@testable import NXCore
@testable import NXModel

/// The iPhone app's name and picture through an install (ShellLook.swift), against a stand-in iPhone: folders for the devices' files,
/// and a runner that answers for xcodebuild, devicectl and build_shell.sh.
final class ShellLookTests: XCTestCase {
    private let fm = FileManager.default
    private var temporary: URL!
    private let titleID = "0100000000010000", bundle = ShellLibrary.defaultBundleID, team = "TEAM123456"
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        temporary = fm.temporaryDirectory.appendingPathComponent("nx-look-" + UUID().uuidString)
        try write("repo/frontend-ios/Package.swift", Data())
        try write("work/DmGame\(titleID).framework/DmGame\(titleID)", Data("code".utf8))
        try write("work/DmGame\(titleID).framework/game.manifest.json",
                  Data(#"{"schema":1,"title_id":"\#(titleID)","name":"Game","loader":"FH","framework_executable":"DmGame\#(titleID)"}"#.utf8))
    }

    override func tearDown() { try? fm.removeItem(at: temporary) }

    private func path(_ name: String) -> String { temporary.path + "/" + name }
    private func write(_ name: String, _ data: Data) throws {
        try fm.createDirectory(atPath: (path(name) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: path(name)))
    }
    private func onDevice(_ file: String, _ device: String = "PHONE-A") -> String { "devices/\(device)/\(bundle)/Documents/\(file)" }

    /// The iPhone's own file, reduced to what matters here. A real one is a theme file (frontend-ios/LauncherTheme/Schemas).
    private struct Choices: Codable { var name: String?; var picture: String? }
    private struct Damaged: Error {}

    private final class Phone: ProcessRunner, @unchecked Sendable {
        var root = "", commands: [String] = [], environments: [[String: String]] = [], decisions: [ShellLookDecision] = [], asked: [String] = []
        /// Words of a devicectl command that fails, as with a locked iPhone.
        var refuses: String?
        /// An app ID that another team has registered.
        var taken: String?
        private var signed = ShellLibrary.defaultBundleID
        /// Called with the words of every command.
        var hears: (String) -> Void = { _ in }
        var project: [String: String] { environments.last ?? [:] }
        func ran(_ words: String) -> Int { commands.filter { $0.contains(words) }.count }

        func capture(_ launch: ProcessLaunch) -> ProcessResult { answer(launch) }
        func stream(_ launch: ProcessLaunch, line: @escaping (String) -> Void) -> Bool { answer(launch).ok }
        func streamLines(_ launch: ProcessLaunch, started: @escaping (RunningProcess) -> Void, line: @escaping (String) -> Void) -> ProcessResult {
            let result = answer(launch)
            if !result.out.isEmpty { line(result.out) }
            return result
        }
        func start(_ launch: ProcessLaunch, onOutput: @escaping (Data) -> Void, onExit: @escaping (Int32) -> Void) throws -> RunningProcess {
            let result = answer(launch)
            onOutput(Data(result.out.utf8))
            onExit(result.status)
            return FakeRunningProcess()
        }

        private func answer(_ launch: ProcessLaunch) -> ProcessResult {
            let a = launch.arguments, fm = FileManager.default, words = a.joined(separator: " ")
            commands.append(words)
            hears(words)
            func value(_ flag: String) -> String { a.firstIndex(of: flag).map { a[$0 + 1] } ?? "" }
            func json(_ result: Any) { try? JSONSerialization.data(withJSONObject: ["result": result]).write(to: URL(fileURLWithPath: value("--json-output"))) }
            if let refuses, words.contains(refuses) { return ProcessResult(status: 1, out: "ERROR: The device is locked.") }
            let device = root + "/devices/" + value("--device"), documents = device + "/" + value("--domain-identifier")
            if words.contains("build_shell.sh") {
                environments.append(launch.environment ?? [:])
                let project = launch.environment!["SHELL_DIR"]!
                for folder in ["/DmShell.xcodeproj", "/Gen"] { try? fm.createDirectory(atPath: project + folder, withIntermediateDirectories: true) }
                try? Data("CODE_SIGN_ENTITLEMENTS = x".utf8).write(to: URL(fileURLWithPath: project + "/Gen/dm.xcconfig"))
                try? Data("com.apple.developer.kernel.increased-memory-limit".utf8).write(to: URL(fileURLWithPath: project + "/Gen/DmShell.entitlements"))
            } else if a.first == "xcodebuild" {
                signed = a.first { $0.hasPrefix("PRODUCT_BUNDLE_IDENTIFIER=") }.map { String($0.dropFirst(26)) } ?? signed
                if signed == taken { return ProcessResult(status: 65, out: "error: No profiles for '\(signed)' were found") }
                try? fm.createDirectory(atPath: value("-derivedDataPath") + "/Build/Products/Release-iphoneos/DmShell.app", withIntermediateDirectories: true)
            } else if words.contains("list devices") {
                json(["devices": ["PHONE-A", "PHONE-B"].map { ["hardwareProperties": ["udid": $0, "reality": "physical", "platform": "iOS"],
                                                               "deviceProperties": ["name": $0], "connectionProperties": ["pairingState": "paired", "transportType": "wired"]] }])
            } else if words.contains("device info apps") {
                json(["apps": ((try? fm.contentsOfDirectory(atPath: device)) ?? []).map { ["bundleIdentifier": $0, "name": "x"] }])
            } else if words.contains("device info files") {
                guard let names = try? fm.contentsOfDirectory(atPath: documents + "/" + value("--subdirectory")) else { return ProcessResult(status: 1, out: "ERROR: no such file") }
                json(["files": names.map { ["relativePath": $0, "metadata": ["size": 1]] }])
            } else if words.contains("device copy from") {
                do { try fm.copyItem(atPath: documents + "/" + value("--source"), toPath: value("--destination")) } catch { return ProcessResult(status: 1, out: "ERROR: no such file") }
            } else if words.contains("device copy to") {
                guard fm.fileExists(atPath: documents) else { return ProcessResult(status: 1, out: "ERROR: the app is not installed") }
                let to = documents + "/" + value("--destination")
                try? fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try? fm.removeItem(atPath: to)
                try? fm.copyItem(atPath: value("--source"), toPath: to)
            } else if words.contains("device install app") {
                try? fm.createDirectory(atPath: device + "/" + signed + "/Documents", withIntermediateDirectories: true)
            }
            return ProcessResult()
        }
    }

    private func installer(_ phone: Phone, device: String = "PHONE-A", mac: ShellLook = .standard, macFile: String? = nil) -> ShellInstaller {
        phone.root = temporary.path
        var i = ShellInstaller(repo: path("repo"), python: "/usr/bin/python3", root: path("shell"), device: device, team: team)
        i.runner = phone
        i.resources = nil
        i.home = path("home")
        i.now = { self.clock }
        i.ensureBanner = { _, _ in nil }
        i.hotSigningIdentity = { _, _, _ in "-" }
        let pictures = path("mac-pictures")
        i.look = ShellLookSource(
            macFileName: ".from-mac", deviceFileName: ".from-device", devicePictureName: ".picture",
            macFile: Data((macFile ?? "standard").utf8), isCustomized: macFile != nil,
            macPicture: { let file = "\(pictures)/\($0).png"; return FileManager.default.fileExists(atPath: file) ? file : nil },
            resolve: { data in
                guard let data else { return mac }
                guard let own = try? JSONDecoder().decode(Choices.self, from: data) else { throw Damaged() }
                return ShellLook(name: own.name ?? mac.name, picture: own.picture ?? mac.picture)
            },
            deviceRead: { _ in },
            decide: { why in phone.asked.append(why); return phone.decisions.isEmpty ? .stop : phone.decisions.removeFirst() })
        return i
    }

    @discardableResult private func install(_ i: ShellInstaller) -> ShellInstaller.Outcome {
        i.install(framework: path("work/DmGame\(titleID).framework"), titleID: titleID, name: "Game", archive: "")
    }

    private func phoneSays(name: String = "NX2Apple", picture: String? = nil, ownLook: Bool = false, macLook: String? = nil, _ device: String = "PHONE-A") throws {
        let beacon = ShellHotInstall.HostBeacon(bundleID: bundle, teamID: team, chain: "", version: "1", expiresAtEpoch: 1_800_500_000, allowsHotPush: true,
                                                certSHA1: String(repeating: "A", count: 40), name: name, picture: picture, ownLook: ownLook, macLook: macLook)
        try write(onDevice(".shell-host.json", device), JSONEncoder().encode(beacon))
    }

    func testAnInstallBuildsTheMacsNameAndPictureIn() throws {
        let picture = Data("mac picture".utf8), digest = ShellLook.digest(picture), phone = Phone()
        try write("mac-pictures/\(digest).png", picture)
        XCTAssertTrue(install(installer(phone, mac: ShellLook(name: "My \"games\" 🎮", picture: digest), macFile: "ocean")).ok)
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "My \"games\" 🎮")
        XCTAssertEqual(phone.project["DM_SHELL_PICTURE"], path("mac-pictures/\(digest).png"))
        XCTAssertEqual(try String(contentsOfFile: path(onDevice(".from-mac")), encoding: .utf8), "ocean", "and the iPhone gets the Mac's colors")
        XCTAssertEqual(phone.asked, [], "a first install has nothing to ask about")
    }

    func testTheIphonesOwnNameAndPictureWin() throws {
        let picture = Data("phone picture".utf8), digest = ShellLook.digest(picture), phone = Phone()
        try write(onDevice(".from-device"), JSONEncoder().encode(Choices(name: "我的游戏", picture: digest)))
        try write(onDevice(".picture"), picture)
        XCTAssertTrue(install(installer(phone, mac: ShellLook(name: "Mac's"))).ok)
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "我的游戏")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(phone.project["DM_SHELL_PICTURE"]))), picture)
    }

    func testTwoIphonesKeepTheirOwnNames() throws {
        try write(onDevice(".from-device", "PHONE-B"), JSONEncoder().encode(Choices(name: "Kids")))
        let phone = Phone()
        for (device, name) in [("PHONE-A", "Family"), ("PHONE-B", "Kids"), ("PHONE-A", "Family")] {
            XCTAssertTrue(install(installer(phone, device: device, mac: ShellLook(name: "Family"))).ok)
            XCTAssertEqual(phone.project["DM_SHELL_NAME"], name)
        }
        XCTAssertEqual(ShellHotInstall.projectLook(root: path("shell")), ShellLook(name: "Family"))
    }

    func testAQuickInstallNeverSkipsANewNameOrPicture() throws {
        let phone = Phone()
        install(installer(phone))
        func builds(_ i: ShellInstaller) -> Int { phone.commands = []; XCTAssertTrue(install(i).ok); return phone.ran("xcodebuild") }

        try phoneSays()
        XCTAssertEqual(builds(installer(phone)), 0, "the same name keeps the quick install")
        XCTAssertEqual(phone.ran("info files"), 0, "which asks the iPhone nothing more")
        XCTAssertEqual(phone.ran(".from-mac"), 0, "and sends no look when there is none")
        XCTAssertEqual(builds(installer(phone, mac: ShellLook(name: "New"))), 1)
        try phoneSays(name: "New")
        XCTAssertEqual(builds(installer(phone, mac: ShellLook(name: "New"))), 0)
        try phoneSays(name: "New", picture: "0123456789abcdef")
        XCTAssertEqual(builds(installer(phone, mac: ShellLook(name: "New"))), 1, "a picture that is no longer wanted")

        try write(onDevice(".from-device"), JSONEncoder().encode(Choices(name: "Phone's")))
        try phoneSays(name: "New", ownLook: true)
        XCTAssertEqual(builds(installer(phone, mac: ShellLook(name: "New"))), 1, "a name asked for on the iPhone")
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Phone's")
        try phoneSays(name: "Phone's", ownLook: true)
        XCTAssertEqual(builds(installer(phone, mac: ShellLook(name: "New"))), 0)
    }

    func testAQuickInstallSendsTheMacsColorsOnlyWhenTheyAreNew() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays(macLook: ShellLook.digest(Data("ocean".utf8)))
        phone.commands = []
        install(installer(phone, macFile: "ocean"))
        XCTAssertEqual(phone.ran("--destination Documents/.from-mac"), 0)
        install(installer(phone, macFile: "violet"))
        XCTAssertEqual(phone.ran("--destination Documents/.from-mac"), 1)
        XCTAssertEqual(phone.ran("xcodebuild"), 0, "colors need no new app")
        install(installer(phone))
        XCTAssertEqual(try String(contentsOfFile: path(onDevice(".from-mac")), encoding: .utf8), "standard", "back to the standard look")
    }

    /// The app writes its status when it opens, so after an install or a new look it says what was true before.
    func testAQuickInstallKnowsWhatTheAppWasGivenSinceItLastOpened() throws {
        let phone = Phone(), named = ShellLook(name: "New")
        install(installer(phone))
        func builds(_ i: ShellInstaller) -> Int { phone.commands = []; XCTAssertTrue(install(i).ok); return phone.ran("xcodebuild") }
        func colors() throws -> String { try String(contentsOfFile: path(onDevice(".from-mac")), encoding: .utf8) }

        try phoneSays()
        XCTAssertEqual(builds(installer(phone, mac: named)), 1)
        XCTAssertEqual(builds(installer(phone, mac: named)), 0, "not opened yet, but the name is there")
        XCTAssertEqual(builds(installer(phone)), 1, "the old name again, which only the status still has")

        install(installer(phone, macFile: "violet"))
        install(installer(phone))
        XCTAssertEqual(try colors(), "standard", "the status names no look, although one was sent")
        try phoneSays(macLook: ShellLook.digest(Data("ocean".utf8)))
        install(installer(phone, macFile: "violet"))
        XCTAssertEqual(builds(installer(phone, macFile: "ocean")), 0)
        XCTAssertEqual(try colors(), "ocean")
    }

    /// The default app ID belongs to another team, and this Mac does not know yet that the iPhone's app has the team's own.
    func testTheChoicesOfAnAppUnderTheTeamsOwnIDWin() throws {
        let phone = Phone(), own = ShellLibrary.teamVariant(team: team)
        phone.taken = bundle
        try write("devices/PHONE-A/\(own)/Documents/.from-device", JSONEncoder().encode(Choices(name: "Phone's")))
        XCTAssertTrue(install(installer(phone, mac: ShellLook(name: "Mac's"))).ok)
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Phone's")
        XCTAssertEqual(ShellHotInstall.projectLook(root: path("shell")), ShellLook(name: "Phone's"))
        XCTAssertEqual(phone.asked, [])

        try write("devices/PHONE-B/\(own)/Documents/.from-device", Data("{".utf8))
        try fm.removeItem(atPath: path("shell"))
        phone.commands = []
        XCTAssertFalse(install(installer(phone, device: "PHONE-B")).ok, "stopped at the question")
        XCTAssertEqual(phone.asked.count, 1)
        XCTAssertEqual(phone.ran("device install app"), 0)
    }

    func testAnIphoneThatCannotBeReadIsAskedAboutAndNeverOverruledSilently() throws {
        try write(onDevice(".from-device"), JSONEncoder().encode(Choices(name: "Phone's")))
        let phone = Phone(), i = installer(phone, mac: ShellLook(name: "Mac's"))
        phone.refuses = "device info"
        XCTAssertFalse(install(i).ok, "stopped")
        XCTAssertEqual(phone.asked, ["ERROR: The device is locked."])
        XCTAssertEqual(phone.ran("xcodebuild") + phone.ran("build_shell.sh"), 0)

        phone.decisions = [.tryAgain, .useMac]
        XCTAssertTrue(install(i).ok)
        XCTAssertEqual(phone.asked.count, 3)
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Mac's")

        phone.refuses = nil
        try write(onDevice(".from-device"), Data("{".utf8))
        phone.decisions = [.useMac]
        XCTAssertTrue(install(i).ok)
        XCTAssertEqual(phone.asked.count, 4, "a damaged file asks too")
    }

    func testAPictureThatIsNotTheChosenOneIsNeverBuiltIn() throws {
        let phone = Phone()
        try write(onDevice(".from-device"), JSONEncoder().encode(Choices(picture: "0123456789abcdef")))
        try write(onDevice(".picture"), Data("half a pict".utf8))
        XCTAssertFalse(install(installer(phone)).ok)
        XCTAssertEqual(phone.asked.count, 1)
        let missing = install(installer(phone, device: "PHONE-B", mac: ShellLook(name: "x", picture: "fedcba9876543210")))
        XCTAssertFalse(missing.ok, "the Mac's own picture is gone")
        XCTAssertEqual(missing.message, L10n.string("shell.look.pictureMissing", .en))
        XCTAssertEqual(phone.asked.count, 1, "which is no question about the iPhone")
        XCTAssertEqual(phone.ran("build_shell.sh"), 0)
    }

    func testALookThatCannotBeSentIsANoteNotAFailure() {
        let phone = Phone()
        phone.refuses = "--destination Documents/.from-mac"
        let outcome = install(installer(phone, macFile: "ocean"))
        XCTAssertTrue(outcome.ok)
        XCTAssertTrue(outcome.message.contains(String(format: L10n.string("shell.look.notSent", .en), "iPhone")), outcome.message)
    }

    func testAnExportTakesTheMacsLookAndAsksNoIphone() throws {
        try write(onDevice(".from-device"), JSONEncoder().encode(Choices(name: "Phone's")))
        let phone = Phone()
        _ = installer(phone, mac: ShellLook(name: "Mac's")).export(framework: path("work/DmGame\(titleID).framework"), titleID: titleID, name: "Game")
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Mac's")
        XCTAssertEqual(phone.ran("devicectl"), 0)
    }

    func testAnInstallerWithoutALookWorksAsBefore() {
        let phone = Phone()
        var i = installer(phone)
        i.look = nil
        XCTAssertTrue(install(i).ok)
        XCTAssertNil(phone.project["DM_SHELL_NAME"])
        XCTAssertEqual(phone.ran("device copy") + phone.ran("info files"), 0)
    }

    // MARK: Apply to iPhone, and renewing a signature

    private final class Deps: DependencyInstalling {
        var pythonPath = "/usr/bin/python3", dotnetPath = "/usr/bin/true", checked = true, allPresent = true, deps: [Dep] = []
        func isInstalling(_ id: String) -> Bool { false }
        func install(_ dep: Dep) -> Task<Void, Never> { Task {} }
    }
    private final class Engine: EngineSyncing { func syncEngine(then: ((Bool) -> Void)?) -> Task<Void, Never> { Task {} } }
    private final class Repo: RepoLocation {
        var path = "", isRepo = true, isGit = false
        init(_ path: String) { self.path = path }
    }
    private final class Target: InstallTarget {
        var installDevice = "PHONE-A", signingTeam = "TEAM123456", exportIPA = false, exportOneGame = false, driveFolder = ""
        var devices: [AppleDevice] = [], xcrun = "/usr/bin/xcrun"
        var readTeams: @Sendable () -> [SigningTeam] = { [SigningTeam(id: "TEAM123456", identity: "x")] }
        func deviceName(_ udid: String) -> String { udid }
        nonisolated func askCopy(_ plan: ShellCopyPlan) -> ShellCopyDecision { .skip }
        nonisolated func setWaiting(_ on: Bool) {}
        nonisolated var waitCancelled: Bool { false }
        func copyEnded() {}
    }

    @MainActor private struct Launcher { let build: BuildStore, theme: ThemeStore, target: Target, kept: [AnyObject] }

    @MainActor private func launcher(_ phone: Phone) -> Launcher {
        let defaults = TestDefaults.make("nxmodel-look-tests"), target = Target(), deps = Deps(), engine = Engine(), repo = Repo(path("repo"))
        defaults.set(path("shell"), forKey: "shellRoot")
        phone.root = temporary.path
        let build = BuildStore(localizer: Localizer(.en), runner: phone, repo: repo, deps: deps, engine: engine, devices: target, defaults: defaults)
        build.home = path("home")
        let theme = ThemeStore(defaults: defaults, pictures: temporary.appendingPathComponent("pictures"))
        build.theme = theme
        return Launcher(build: build, theme: theme, target: target, kept: [deps, engine, repo])
    }

    @MainActor private func apply(_ l: Launcher) -> ThemeStore.Applying {
        l.build.applyLook()
        let end = Date().addingTimeInterval(20)
        while l.build.running, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(l.build.running)
        return l.theme.applying
    }

    @MainActor func testApplyNeedsAnIphoneAndAGameOnIt() {
        let phone = Phone(), l = launcher(phone)
        XCTAssertEqual(apply(l), .failed(l.build.t("appearance.apply.noGames")))
        l.target.installDevice = ""
        XCTAssertEqual(apply(l), .failed(l.build.t("appearance.apply.noDevice")))
        XCTAssertEqual(phone.commands, [])
    }

    @MainActor func testApplySendsColorsAndInstallsOnlyForANewNameOrPicture() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays()
        let l = launcher(phone)
        l.theme.choose(.palette(.ocean))
        phone.commands = []
        XCTAssertEqual(apply(l), .done(String(format: l.build.t("appearance.apply.sent"), "PHONE-A")))
        XCTAssertEqual(try ThemeFile.decode(Data(contentsOf: URL(fileURLWithPath: path(onDevice(ThemeFile.fromMac))))).options, l.theme.options)
        XCTAssertEqual(phone.ran("xcodebuild"), 0)

        l.theme.choose(AppName("Family")!)
        XCTAssertEqual(apply(l), .done(String(format: l.build.t("appearance.apply.installed"), "PHONE-A")))
        XCTAssertEqual(phone.ran("xcodebuild"), 1)
        XCTAssertEqual(phone.ran("device install app"), 1)
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Family")
        XCTAssertEqual(try ThemeFile.decode(Data(contentsOf: URL(fileURLWithPath: path(onDevice(ThemeFile.fromMac))))).options.name, AppName("Family"))
    }

    @MainActor func testApplyInstallsWhenOnlyAnOldStatusHasTheName() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays()
        let l = launcher(phone), installed = ThemeStore.Applying.done(String(format: l.build.t("appearance.apply.installed"), "PHONE-A"))
        l.theme.choose(AppName("Family")!)
        XCTAssertEqual(apply(l), installed)
        l.theme.choose(.standard as AppName)
        XCTAssertEqual(apply(l), installed, "the app was not opened, so its status still has this name")
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "NX2Apple")
        XCTAssertEqual(apply(l), .done(String(format: l.build.t("appearance.apply.sent"), "PHONE-A")))
        try phoneSays(name: "Another Mac's")
        XCTAssertEqual(apply(l), installed)
    }

    @MainActor func testAChoiceMadeDuringApplyIsNotCalledDone() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays()
        let l = launcher(phone)
        l.theme.choose(.palette(.ocean))
        phone.hears = { words in
            guard words.contains("device copy to"), l.theme.accent != .palette(.violet) else { return }
            DispatchQueue.main.sync { MainActor.assumeIsolated {
                l.theme.choose(.palette(.violet))
                XCTAssertEqual(l.theme.applying, .running)
            } }
        }
        XCTAssertEqual(apply(l), .idle)
    }

    @MainActor func testApplyAsksOnce() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays()
        try write(onDevice(ThemeFile.fromDevice), Data("{".utf8))
        let l = launcher(phone)
        l.theme.choose(AppName("Family")!)
        var asked = 0
        let answers = l.theme.$question.sink { question in
            guard question != nil else { return }
            asked += 1
            DispatchQueue.main.async { l.theme.answer(.useMac) }
        }
        XCTAssertEqual(apply(l), .done(String(format: l.build.t("appearance.apply.installed"), "PHONE-A")))
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Family")
        answers.cancel()
    }

    @MainActor func testApplyToAnIphoneWithoutTheAppSaysWhatToDo() {
        let phone = Phone()
        install(installer(phone))
        let l = launcher(phone)
        l.target.installDevice = "PHONE-B"
        XCTAssertEqual(apply(l), .failed(l.build.t("appearance.apply.noGames")))
    }

    @MainActor func testApplySaysWhatWentWrong() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays()
        let l = launcher(phone)
        l.theme.choose(.palette(.ocean))
        phone.refuses = "device copy to"
        XCTAssertEqual(apply(l), .failed(String(format: l.build.t("shell.look.notSent"), "PHONE-A")))
        phone.refuses = "xcodebuild"
        l.theme.choose(AppName("Family")!)
        guard case .failed(let why) = apply(l) else { return XCTFail() }
        XCTAssertTrue(why.contains("The device is locked."), why)
    }

    @MainActor func testStopEndsApply() throws {
        let phone = Phone()
        install(installer(phone))
        try phoneSays()
        let l = launcher(phone)
        for (step, name) in [("device info files", "One"), ("xcodebuild", "Two")] {
            l.theme.choose(AppName(name)!)
            phone.hears = { words in
                guard words.contains(step) else { return }
                if Thread.isMainThread { MainActor.assumeIsolated { l.build.stopping = true } }
                else { DispatchQueue.main.sync { MainActor.assumeIsolated { l.build.stop() } } }
            }
            XCTAssertEqual(apply(l), .failed(l.build.t("msg.stopped")), step)
            XCTAssertEqual(phone.ran("device install app"), 1, "only the first install")
        }
    }

    /// The project on this Mac was last made for another iPhone, or before the name changed.
    @MainActor func testRenewingASignatureKeepsEachIphonesName() throws {
        let phone = Phone()
        try write(onDevice(ThemeFile.fromDevice, "PHONE-B"), ThemeFile.encode(ThemeOptions(name: AppName("Kids"))))
        install(installer(phone, mac: ShellLook(name: "Family")))
        let l = launcher(phone)
        l.theme.choose(AppName("Family")!)
        func renew(_ device: String) {
            phone.environments = []
            let ended = expectation(description: device)
            l.build.resignOnDevice(app: ShellInstall.appPath(root: path("shell")), device: device) { ended.fulfill() }
            wait(for: [ended], timeout: 20)
            XCTAssertEqual(l.build.installedOn, device, l.build.doneNote)
        }
        renew("PHONE-A")
        XCTAssertEqual(phone.environments.count, 0, "the same name reuses the project")
        renew("PHONE-B")
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Kids")
        renew("PHONE-A")
        XCTAssertEqual(phone.project["DM_SHELL_NAME"], "Family")
        XCTAssertFalse(l.build.shellUpdatedOnDevice, "a name is no new version of the app")
    }
}
