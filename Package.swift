// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Athenal",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .executable(name: "Athenal", targets: ["AthenalApp"]),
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
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
            ],
            path: "Sources/AthenalApp",
        ),
    ],
    swiftLanguageModes: [.v6],
)
