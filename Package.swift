// swift-tools-version: 6.4

import PackageDescription

let settings: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
  .strictMemorySafety(),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "nookshot",
  platforms: [.macOS(.v15)],
  products: [
    .library(
      name: "Nookshot",
      targets: ["Nookshot"]
    ),
    .executable(
      name: "nookshot",
      targets: ["NookshotCLI"]
    ),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(url: "https://github.com/apple/swift-system", from: "1.9.1"),
  ],
  targets: [
    .target(
      name: "Nookshot",
      swiftSettings: settings
    ),
    .executableTarget(
      name: "NookshotCLI",
      dependencies: [
        "Nookshot",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "SystemPackage", package: "swift-system"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NookshotTests",
      dependencies: ["Nookshot"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NookshotCLITests",
      dependencies: ["NookshotCLI"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
