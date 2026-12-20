// swift-tools-version: 6.2

import PackageDescription

let package = Package(
  name: "EnterpriseSSOBridge",
  platforms: [.macOS(.v26)],
  products: [
    .library(name: "BridgeCore", targets: ["BridgeCore"]),
    .executable(name: "enterprise-sso-bridge", targets: ["EnterpriseSSOBridge"]),
  ],
  dependencies: [
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
  ],
  targets: [
    .target(name: "BridgeCore"),
    .executableTarget(
      name: "EnterpriseSSOBridge",
      dependencies: ["BridgeCore", .product(name: "Sparkle", package: "Sparkle")]
    ),
    .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"]),
  ]
)
