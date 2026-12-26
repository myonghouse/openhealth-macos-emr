// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "OpenHealthEMR", platforms: [.macOS(.v14)],
  products: [
    .executable(name: "OpenHealthEMR", targets: ["OpenHealthEMR"]),
    .library(name: "ChartKit", targets: ["ChartKit"]),
  ],
  dependencies: [
    .package(
      url: "https://github.com/myonghouse/openhealth-macos-app.git",
      revision: "60f4a0bcdc80a2471abdbc98e27fc45698a31467")
  ],
  targets: [
    .target(
      name: "ChartKit", dependencies: [.product(name: "FHIRKit", package: "openhealth-macos-app")]),
    .executableTarget(name: "OpenHealthEMR", dependencies: ["ChartKit"]),
    .testTarget(name: "WorkspaceTests", dependencies: ["OpenHealthEMR", "ChartKit"]),
    .testTarget(name: "ChartKitTests", dependencies: ["ChartKit"]),
  ])
