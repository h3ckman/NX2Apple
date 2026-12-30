import LauncherTheme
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
}
