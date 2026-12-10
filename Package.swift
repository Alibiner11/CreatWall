// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "CreatWall", defaultLocalization: "en", platforms: [.macOS(.v15)],
  products: [.executable(name: "CreatWall", targets: ["CreatWall"])],
  dependencies: [.package(path: "ThirdParty/WinMux")],
  targets: [
    .systemLibrary(name: "CCUPS", path: "Sources/CCUPS"),
    .executableTarget(name: "CreatWall", dependencies: [
      "CCUPS",
      .product(name: "CreatWallWindowManagement", package: "WinMux"),
    ], resources: [.process("Resources")]),
    .testTarget(name: "CreatWallTests", dependencies: ["CreatWall"]),
  ], swiftLanguageModes: [.v5]
)
