// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "OpenHealthEMR", platforms: [.macOS(.v14)],
  products: [
    .library(name: "FHIRKit", targets: ["FHIRKit"]),
    .executable(name: "OpenHealthEMR", targets: ["OpenHealthEMR"]),
    .library(name: "ChartKit", targets: ["ChartKit"]),
  ],
  targets: [
    .target(name: "FHIRKit"),
    .target(name: "FHIRBrowser", dependencies: ["FHIRKit"]),
    .testTarget(name: "FHIRKitTests", dependencies: ["FHIRKit"]),
    .target(name: "ChartKit", dependencies: ["FHIRKit"]),
    .executableTarget(name: "OpenHealthEMR", dependencies: ["ChartKit", "FHIRBrowser"]),
    .testTarget(name: "WorkspaceTests", dependencies: ["OpenHealthEMR", "ChartKit"]),
    .testTarget(name: "ChartKitTests", dependencies: ["ChartKit"]),
  ])
