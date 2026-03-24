// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "BrowserProfileLight",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "BrowserProfileLight", targets: ["AutofillExtractor"]),
        .executable(name: "browser-profile-cli", targets: ["AutofillCLI"]),
    ],
    targets: [
        .target(name: "AutofillExtractor"),
        .executableTarget(name: "AutofillCLI", dependencies: ["AutofillExtractor"]),
        .testTarget(name: "AutofillExtractorTests", dependencies: ["AutofillExtractor"]),
    ]
)
