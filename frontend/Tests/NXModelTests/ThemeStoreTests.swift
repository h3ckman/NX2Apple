import LauncherTheme
import NXCore
import XCTest
@testable import NXModel

/// The Mac's own look, kept for the next start and drawn at once.
@MainActor final class ThemeStoreTests: XCTestCase {
    override func tearDown() {
        LiveTheme.shared.colors = .standard
        super.tearDown()
    }

    func testAChoiceIsKeptAndDrawnAtOnce() {
        let defaults = TestDefaults.make("ThemeStoreTests")
        let store = ThemeStore(defaults: defaults)
        XCTAssertEqual(store.options, ThemeOptions())
        store.choose(.palette(.ocean))
        store.choose(.tinted)
        XCTAssertEqual(store.options, ThemeOptions(accent: .palette(.ocean), background: .tinted))
        XCTAssertEqual(LiveTheme.shared.colors, ThemeColors(accent: .palette(.ocean), background: .tinted))
        XCTAssertEqual(ThemeStore(defaults: defaults).options, store.options, "kept for the next start of the launcher")
    }

    func testTheIPhonesIconIsKept() {
        let defaults = TestDefaults.make("ThemeStoreTests")
        let store = ThemeStore(defaults: defaults)
        XCTAssertEqual(store.icon, .standard)
        store.choose(.builtIn("DPad"))
        XCTAssertEqual(ThemeStore(defaults: defaults).options, ThemeOptions(icon: .builtIn("DPad")))
        store.choose(ThemeIcon.standard)
        XCTAssertNil(defaults.object(forKey: ThemeStore.key))
    }

    /// The iPhone app follows what is set here, and "nothing set" is today's look, so the standard choices leave no entry.
    func testTheStandardLookLeavesNoEntry() {
        let defaults = TestDefaults.make("ThemeStoreTests")
        let store = ThemeStore(defaults: defaults)
        store.choose(.custom(ThemeColor(hex: "#336699")!))
        store.choose(.black)
        XCTAssertNotNil(defaults.data(forKey: ThemeStore.key))
        store.choose(ThemeAccent.standard)
        store.choose(ThemeBackground.standard)
        XCTAssertEqual(store.options, ThemeOptions())
        XCTAssertNil(defaults.object(forKey: ThemeStore.key))
        XCTAssertEqual(LiveTheme.shared.colors, .standard)
    }

    /// The colors belong to the whole app, so making a store (a second window, a gallery scene) must not change them.
    func testOnlyShowingAStoreDrawsItsColors() {
        let defaults = TestDefaults.make("ThemeStoreTests")
        ThemeStore(defaults: defaults).choose(.palette(.violet))
        LiveTheme.shared.colors = .standard
        let next = ThemeStore(defaults: defaults)
        XCTAssertEqual(LiveTheme.shared.colors, .standard)
        next.show()
        XCTAssertEqual(LiveTheme.shared.colors, ThemeColors(accent: .palette(.violet), background: .standard))
    }

    func testAnUnreadableEntryIsTheStandardLookAndStaysUntilAChoice() {
        for entry in ["not a theme", #"{"version": 99, "accent": {"palette": "ocean"}}"#] {
            let defaults = TestDefaults.make("ThemeStoreTests")
            defaults.set(Data(entry.utf8), forKey: ThemeStore.key)
            let store = ThemeStore(defaults: defaults)
            XCTAssertEqual(store.options, ThemeOptions(), entry)
            XCTAssertEqual(defaults.data(forKey: ThemeStore.key), Data(entry.utf8), "a newer launcher can still read it")
            store.choose(.palette(.ice))
            XCTAssertEqual(ThemeStore(defaults: defaults).options, ThemeOptions(accent: .palette(.ice)))
        }
    }

    // MARK: The iPhone app's name and picture

    private func png() -> Data {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return try! ThemePicture.png(context.makeImage()!)
    }

    func testTheNameIsKeptAndTheStandardOneLeavesNoEntry() {
        let defaults = TestDefaults.make("ThemeStoreTests"), store = ThemeStore(defaults: defaults)
        store.choose(AppName("Living room")!)
        XCTAssertEqual(ThemeStore(defaults: defaults).name, AppName("Living room"))
        store.choose(AppName.standard)
        XCTAssertNil(defaults.object(forKey: ThemeStore.key))
    }

    func testAPictureIsCopiedAndTheOldOneGoes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("theme-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = TestDefaults.make("ThemeStoreTests"), store = ThemeStore(defaults: defaults, pictures: folder)
        try store.usePicture(png())
        guard case .picture(let digest) = store.icon else { return XCTFail("\(store.icon)") }
        XCTAssertEqual(digest, ShellLook.digest(try Data(contentsOf: XCTUnwrap(store.pictureFile))), "the installer names it the same way")
        let other = folder.appendingPathComponent("0123456789abcdef.png")
        try Data().write(to: other)
        store.choose(ThemeIcon.builtIn("DPad"))
        XCTAssertNotNil(store.pictureFile, "kept to go back to")
        try store.usePicture(png())
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
        XCTAssertThrowsError(try store.usePicture(Data("no picture".utf8)))
        XCTAssertEqual(store.icon, .picture(digest), "a file that cannot be used changes nothing")
        XCTAssertNotNil(ThemeStore(defaults: defaults, pictures: folder).pictureFile)
    }

    func testTheInstallerGetsTheRulesOfWhoWins() throws {
        let store = ThemeStore(defaults: TestDefaults.make("ThemeStoreTests"))
        XCTAssertFalse(store.source(deviceName: "iPhone").isCustomized)
        store.choose(AppName("Mac's")!)
        store.choose(.palette(.ocean))
        let source = store.source(deviceName: "iPhone")
        XCTAssertTrue(source.isCustomized)
        XCTAssertEqual(try ThemeFile.decode(source.macFile).options, store.options)
        XCTAssertEqual(try source.resolve(nil), ShellLook(name: "Mac's"))
        let own = ThemeOptions(icon: .picture("0123456789abcdef"), name: AppName("Phone's"))
        XCTAssertEqual(try source.resolve(ThemeFile.encode(own)), ShellLook(name: "Phone's", picture: "0123456789abcdef"))
        XCTAssertThrowsError(try source.resolve(Data("{".utf8)))
        XCTAssertThrowsError(try source.resolve(Data(#"{"version":1,"name":7}"#.utf8)), "a name this app cannot read is not the same as none")
    }

    func testTheIphonesOwnChoicesAreRemembered() throws {
        let defaults = TestDefaults.make("ThemeStoreTests"), store = ThemeStore(defaults: defaults)
        let own = ThemeOptions(accent: .palette(.ice), name: AppName("Phone's"))
        store.source(deviceName: "iPhone").deviceRead(try ThemeFile.encode(own))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(store.onDevice, own)
        XCTAssertEqual(ThemeStore(defaults: defaults).onDevice, own)
        store.source(deviceName: "iPhone").deviceRead(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(store.onDevice, ThemeOptions())
    }

    func testTheInstallWaitsForAnAnswer() {
        let store = ThemeStore(defaults: TestDefaults.make("ThemeStoreTests")), source = store.source(deviceName: "Kids’ iPhone")
        for answer in [ShellLookDecision.tryAgain, .useMac, .stop] {
            let answered = expectation(description: "\(answer)")
            DispatchQueue.global().async {
                XCTAssertEqual(source.decide("locked"), answer)
                answered.fulfill()
            }
            while store.question == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(store.question, .init(device: "Kids’ iPhone", why: "locked"))
            store.answer(answer)
            XCTAssertNil(store.question)
            wait(for: [answered], timeout: 5)
        }
    }
}
