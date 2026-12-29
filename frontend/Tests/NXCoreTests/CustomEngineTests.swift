import XCTest
@testable import NXCore

/// What an app reads about a custom engine from its Info.plist, the Custom channel's addresses and what the engine row offers.
final class CustomEngineTests: XCTestCase {
    private let key = Data(repeating: 7, count: 32).base64EncodedString()

    private func info(_ repository: String = "someone/nxnative", key: String? = nil, built: String = "2026-12-29T20:11:05Z") -> [String: Any] {
        [CustomEngine.repositoryKey: repository, CustomEngine.publicKeyKey: key ?? self.key, CustomEngine.builtKey: built]
    }

    func testTheThreeValuesOfInfoPlistMakeACustomEngine() throws {
        let custom = try XCTUnwrap(CustomEngine(info: info()))
        XCTAssertEqual(custom.repository, "someone/nxnative")
        XCTAssertEqual(custom.publicKey, key)
        XCTAssertEqual(custom.built, "2026-12-29T20:11:05Z")
    }

    func testAnAppWithoutThemHasNone() {
        XCTAssertNil(CustomEngine(info: nil))
        XCTAssertNil(CustomEngine(info: ["CFBundleName": "NX2Apple"]))
        for missing in [CustomEngine.repositoryKey, CustomEngine.publicKeyKey, CustomEngine.builtKey] {
            var some = info(); some[missing] = nil
            XCTAssertNil(CustomEngine(info: some), missing)
        }
    }

    /// Every value becomes part of an address or decides what installs, so a wrong one gives no Custom channel at all.
    func testAMalformedValueIsRefused() {
        for repository in ["", "nxnative", "a/b/c", "someone/", "/nxnative", "../nxnative", "someone/..", "some one/nxnative", "https://github.com/a/b", "a/b?x=1"] {
            XCTAssertNil(CustomEngine(info: info(repository)), repository)
        }
        for bad in ["", "not base64!", Data(repeating: 7, count: 31).base64EncodedString()] { XCTAssertNil(CustomEngine(info: info(key: bad)), bad) }
        for built in ["", "2026-12-29", "2026-13-40T00:00:00Z"] { XCTAssertNil(CustomEngine(info: info(built: built)), built) }
    }

    func testCustomIsReadFromTheReleaseOfItsRepository() throws {
        let custom = try XCTUnwrap(CustomEngine(info: info()))
        let base = "https://github.com/someone/nxnative/releases/download/engine-custom/"
        XCTAssertEqual(EngineChannel.custom.manifestURL(version: "1.2.3", custom: custom)?.absoluteString, base + "latest.json")
        XCTAssertEqual(EngineChannel.custom.signatureURL(version: "1.2.3", custom: custom)?.absoluteString, base + "latest.json.sig")
        XCTAssertEqual(EngineChannel.custom.assetURLs("e.zip", version: "1.2.3", sources: [base], custom: custom).map(\.absoluteString), [base + "e.zip"])
        XCTAssertNil(EngineChannel.custom.manifestURL(version: "1.2.3"), "an app without a custom engine has no address for it")
        XCTAssertEqual(EngineChannel.stable.manifestURL(version: "1.2.3", custom: custom), EngineChannel.stable.manifestURL(version: "1.2.3"))
    }

    func testTheRowOffersCustomOnlyInAnAppThatHasIt() {
        XCTAssertEqual(EngineChannelChoice(selected: .custom, standing: .unknown, hasCustom: true).options, [.stable, .experimental, .custom])
        XCTAssertEqual(EngineChannelChoice(selected: .stable, standing: .unknown).options, [.stable, .experimental])
        let behind = EngineChannelChoice(selected: .custom, standing: .notAhead, hasCustom: true)
        XCTAssertEqual(behind.options, [.stable, .custom], "Experimental is not offered while it is not ahead of Stable")
        XCTAssertNil(behind.noteKey)
        XCTAssertFalse(behind.offersBackToStable)
        XCTAssertFalse(EngineChannelChoice.allowsSwitch(to: .experimental, from: .custom, standing: .notAhead))
    }

    func testTheControllerStepsThroughTheOfferedChannels() {
        let all = EngineChannelChoice(selected: .custom, standing: .ahead, hasCustom: true)
        XCTAssertEqual(all.next(after: .stable), .experimental)
        XCTAssertEqual(all.next(after: .experimental), .custom)
        XCTAssertEqual(all.next(after: .custom), .stable)
        XCTAssertEqual(EngineChannelChoice(selected: .stable, standing: .notAhead).next(after: .stable), .stable)
    }

    func testSwitchesToAndFromCustomSayWhatChanges() {
        XCTAssertEqual(EngineChannel.stable.switchWarningKey(to: .custom), "engine.switch.toCustom")
        XCTAssertEqual(EngineChannel.experimental.switchWarningKey(to: .custom), "engine.switch.toCustom")
        XCTAssertEqual(EngineChannel.custom.switchWarningKey(to: .stable), "engine.switch.fromCustom")
        XCTAssertEqual(EngineChannel.custom.switchWarningKey(to: .experimental), "engine.switch.fromCustom")
        XCTAssertNil(EngineChannel.custom.switchWarningKey(to: .custom))
    }

    func testACustomEngineIsNamedByItsLocalDate() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        XCTAssertEqual(CustomEngine.label("2026-12-29T23:11:05Z", timeZone: berlin), "2026-12-30 00:11")
    }

    func testTheManifestCarriesTheInterfaceItNeeds() throws {
        let pin = String(repeating: "a", count: 40)
        func manifest(_ extra: String) -> Data {
            Data("""
            {"version":"1","pin":"\(pin)","engine_id":"\(pin)-0123456789ab","engine":{"asset":"e.zip","sha256":"\(String(repeating: "0", count: 64))"}\(extra)}
            """.utf8)
        }
        XCTAssertEqual(try EngineManifest.decode(manifest(",\"interface\":3")).interface, 3)
        XCTAssertNil(try EngineManifest.decode(manifest("")).interface, "a manifest from before the field")
    }
}
