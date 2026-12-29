// swift-tools-version: 6.0
import PackageDescription

// Lives inside the shell, as PadDiagram does, so the launcher's bundled copy is self-contained.
let package = Package(
    name: "LauncherTheme",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "LauncherTheme", targets: ["LauncherTheme"])],
    dependencies: [.package(path: "../ColorTokensKit")],
    targets: [.target(name: "LauncherTheme", dependencies: ["ColorTokensKit"])]
)
