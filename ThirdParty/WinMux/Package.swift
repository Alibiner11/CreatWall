// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CreatWallWindowManagement",
    platforms: [.macOS(.v13)],
    products: [.library(name: "CreatWallWindowManagement", targets: ["AppBundle"]),
        .executable(name: "creatwall-windows", targets: ["Cli"])],
    dependencies: [
        .package(path: "ShellParserGenerated"),
        .package(url: "https://github.com/InerziaSoft/ISSoundAdditions.git", exact: "2.0.1"),
        .package(url: "https://github.com/LebJe/TOMLKit.git", exact: "0.5.5"),
        .package(url: "https://github.com/rxhanson/MASShortcut", revision: "2f9fbb3f959b7a683c6faaf9638d22afad37a235"),
        .package(url: "https://github.com/apple/swift-collections.git", exact: "1.3.0"),
        .package(url: "https://github.com/soffes/HotKey.git", exact: "0.2.1"),
    ],
    targets: [
        .executableTarget(name: "Cli", dependencies: ["Common"]),
        .target(name: "PrivateApi", path: "Sources/PrivateApi", publicHeadersPath: "include"),
        .target(name: "Common", dependencies: [.product(name: "Collections", package: "swift-collections")]),
        .target(name: "AppBundle", dependencies: [
            .product(name: "Collections", package: "swift-collections"),
            .product(name: "HotKey", package: "HotKey"),
            .product(name: "ISSoundAdditions", package: "ISSoundAdditions"),
            .product(name: "MASShortcut", package: "MASShortcut"),
            .product(name: "ShellParserGenerated", package: "ShellParserGenerated"),
            .product(name: "TOMLKit", package: "TOMLKit"),
            "Common", "PrivateApi",
        ], exclude: ["ui/marketing", "initAppBundle.swift"], resources: [.copy("Resources/default-config.toml"), .copy("Resources/ThirdPartyNotices")],
            swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        .testTarget(name: "EmbeddedWindowManagementTests", dependencies: ["AppBundle", "Common"], path: "Tests", resources: [.copy("Fixtures")]),
    ]
)
