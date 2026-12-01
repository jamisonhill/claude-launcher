// swift-tools-version:5.9
// Swift Package Manager manifest.
// We build a plain executable here; build.sh wraps the binary in a real
// macOS .app bundle (with an Info.plist) so it behaves like a normal app.

import PackageDescription

let package = Package(
    name: "ClaudeLauncher",
    platforms: [
        // macOS 14 is the minimum for `Section(isExpanded:)`, which is what
        // gives the sidebar its collapsible disclosure triangles.
        .macOS(.v14)
    ],
    dependencies: [
        // In-app Send Feedback form; reports land in this repo's REPORTS.md.
        .package(url: "https://github.com/jamisonhill/ObedFeedback", branch: "main"),
        // Check for Updates… — the Obed Works standard for direct-download Mac
        // apps. EdDSA-signed appcast on obedworks.com (see publish.sh).
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        .executableTarget(
            name: "ClaudeLauncher",
            dependencies: [
                .product(name: "ObedFeedback", package: "ObedFeedback"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/ClaudeLauncher",
            // build.sh/release.sh put Sparkle.framework in Contents/Frameworks,
            // the standard place; SwiftPM's default rpath only looks beside
            // the binary.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
