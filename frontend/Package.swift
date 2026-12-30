// swift-tools-version:6.0
import PackageDescription

// The import rules are in ARCHITECTURE.md. Each target may only import the ones above it:
// NXCore (Foundation), NXModel (NXCore, LauncherTheme), NXLauncher (NXModel, NXCore, LauncherTheme), NX2Apple (all).
// All targets build in Swift 5 mode for now: NXCore does not build in Swift 6 mode yet (LauncherWork.counts, PipeReader).
let package = Package(
    name: "NX2Apple",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "../frontend-ios/PadDiagram"), .package(path: "../frontend-ios/LauncherTheme")],
    targets: [
        .target(name: "NXCore", path: "Sources/NXCore"),
        .target(name: "NXModel", dependencies: ["NXCore", "LauncherTheme"], path: "Sources/NXModel"),
        .target(name: "NXLauncher", dependencies: ["NXModel", "NXCore", "LauncherTheme"], path: "Sources/NXLauncher"),
        .executableTarget(name: "NX2Apple", dependencies: ["NXLauncher", "NXModel", "NXCore", "LauncherTheme", "PadDiagram", .product(name: "PadHardware", package: "PadDiagram")], path: "Sources/NX2Apple",
                          exclude: ["DesignGallery/COVERAGE.md"]),   // the state gallery's coverage list, written by GalleryCoverageTests
        // Tests of the pure logic: they link NXCore only, so they run without SwiftUI.
        .testTarget(name: "NXCoreTests", dependencies: ["NXCore"]),
        // Tests of the stores: they link NXModel and NXCore, never SwiftUI.
        .testTarget(name: "NXModelTests", dependencies: ["NXModel", "NXCore", "LauncherTheme"]),
        .testTarget(name: "NX2AppleTests", dependencies: ["NX2Apple", "NXLauncher", "NXModel", "NXCore", "LauncherTheme", "PadDiagram"])
    ],
    swiftLanguageModes: [.v5]
)
