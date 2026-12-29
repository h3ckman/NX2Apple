import Foundation

/// The engine of a repository other than NX2Apple's, for an app that is built with one: where it is published, whose key signs it, and
/// how new the one in the app is. `tools/custom_engine.py stamp` writes these values into Info.plist when the checkout holds both
/// `.engine-source` and `frontend/engine-custom.pub`. An app without them has no Custom channel.
///
/// In an app that has one, the engine in the bundle belongs to Custom, and Stable and Experimental stay NX2Apple's own.
package struct CustomEngine: Equatable {
    /// The pre-release tag the engine is published under in `repository`. It is fixed, as the experimental one is.
    package static let tag = "engine-custom"

    package static let repositoryKey = "NX2AppleEngineRepository"
    package static let publicKeyKey = "NX2AppleEnginePublicKey"
    package static let builtKey = "NX2AppleEngineBuilt"

    /// `owner/name` on GitHub.
    package let repository: String
    /// The base64 of the 32 raw bytes of the Ed25519 key that signs this repository's `latest.json`.
    package let publicKey: String
    /// The time of the commit the app and its engine were built from ("2026-12-29T20:11:05Z"). A published engine names its own the same way.
    package let built: String

    /// nil when a value could not be used as it is: the repository becomes part of an address and the key decides what installs.
    package init?(repository: String, publicKey: String, built: String) {
        guard Self.isRepository(repository), Data(base64Encoded: publicKey)?.count == 32, EngineManifest.date(built) != nil else { return nil }
        self.repository = repository
        self.publicKey = publicKey
        self.built = built
    }

    package init?(info: [String: Any]?) {
        guard let repository = info?[Self.repositoryKey] as? String, let key = info?[Self.publicKeyKey] as? String,
              let built = info?[Self.builtKey] as? String else { return nil }
        self.init(repository: repository, publicKey: key, built: built)
    }

    /// Where the assets of the release live.
    package var releaseBase: String { "https://github.com/" + repository + "/releases/download/" + Self.tag + "/" }

    /// The engine in the app bundle, as Settings names it.
    package func appEngine(id: String) -> EngineUpdate.Engine {
        EngineUpdate.Engine(id: id, version: Self.label(built), built: built)
    }

    /// What Settings calls an engine of this channel: its time, in the player's time zone. Several share one app version.
    package static func label(_ built: String, timeZone: TimeZone = .current) -> String {
        guard let date = EngineManifest.date(built) else { return built }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    private static func isRepository(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
        }
    }
}
