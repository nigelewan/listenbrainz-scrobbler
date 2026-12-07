// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ListenBrainzScrobbler",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "ScrobblerCore"),
        .executableTarget(
            name: "ListenBrainzScrobbler",
            dependencies: ["ScrobblerCore"]
        ),
        .testTarget(
            name: "ScrobblerCoreTests",
            dependencies: ["ScrobblerCore"],
            resources: [
                .copy("Resources/tagged.m4a"),
                .copy("Resources/tagged-other-release.m4a"),
                .copy("Resources/tagged-v24.mp3"),
                .copy("Resources/tagged-v23.mp3"),
                .copy("Resources/untagged.mp3"),
                .copy("Resources/untagged.m4a"),
            ]
        ),
    ]
)
