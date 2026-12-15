// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Athenal",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .executable(name: "Athenal", targets: ["AthenalApp"]),
        .executable(name: "AthenalDaemon", targets: ["AthenalDaemon"]),
        .executable(name: "athenal-pty-exec", targets: ["AthenalPtyExec"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/lakr233/libghostty-spm.git",
            exact: "2.2.2026120701",
        ),
    ],
    targets: [
        .executableTarget(
            name: "AthenalApp",
            dependencies: [
                "AthenalCore",
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
            ],
            path: "Sources/AthenalApp",
        ),
        .target(
            name: "AthenalCore",
            path: "Sources/AthenalCore",
            resources: [.process("Localization")],
        ),
        .executableTarget(
            name: "AthenalDaemon",
            dependencies: ["AthenalCore"],
            path: "Sources/AthenalDaemon",
        ),
        .executableTarget(
            name: "AthenalPtyExec",
            path: "Sources/AthenalPtyExec",
        ),
        .testTarget(
            name: "AthenalCoreTests",
            dependencies: ["AthenalCore"],
            path: "Tests/AthenalCoreTests",
        ),
    ],
    swiftLanguageModes: [.v6],
)
