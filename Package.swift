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
    .executable(
      name: "nookshot",
      targets: ["NookshotApp"]
    )
  ],
  targets: [
    .target(
      name: "NookshotCore",
      swiftSettings: settings
    ),
    .target(
      name: "NookshotFilm",
      dependencies: ["NookshotCore"],
      swiftSettings: settings
    ),
    .target(
      name: "NookshotInterface",
      dependencies: ["NookshotCore", "NookshotFilm"],
      swiftSettings: settings
    ),
    .target(
      name: "NookshotSystem",
      dependencies: ["NookshotCore", "NookshotFilm", "NookshotInterface"],
      swiftSettings: settings
    ),
    .executableTarget(
      name: "NookshotApp",
      dependencies: ["NookshotCore", "NookshotInterface", "NookshotSystem"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NookshotCoreTests",
      dependencies: ["NookshotCore"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NookshotFilmTests",
      dependencies: ["NookshotCore", "NookshotFilm"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NookshotInterfaceTests",
      dependencies: ["NookshotCore", "NookshotFilm", "NookshotInterface"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NookshotSystemTests",
      dependencies: ["NookshotCore", "NookshotInterface", "NookshotSystem", "NookshotApp"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
