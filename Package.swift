// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "OpenHealthEMR", platforms: [.macOS(.v14)],
  products: [
    .library(name: "FHIRKit", targets: ["FHIRKit"]),
    .executable(name: "OpenHealthEMR", targets: ["OpenHealthEMR"]),
    .library(name: "ChartKit", targets: ["ChartKit"]),
  ],
  dependencies: [
    .package(name: "OpenHealthViewer", path: "../openhealth-swift-imaging-viewer"),
    .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.31.1"),
  ],
  targets: [
    .target(name: "FHIRKit"),
    .target(name: "FHIRBrowser", dependencies: ["FHIRKit"]),
    .testTarget(name: "FHIRKitTests", dependencies: ["FHIRKit"]),
    .target(name: "ChartKit", dependencies: ["FHIRKit"]),
    .executableTarget(
      name: "OpenHealthEMR",
      dependencies: [
        "ChartKit", "FHIRBrowser", .product(name: "ImagingViewerUI", package: "OpenHealthViewer"),
        .product(name: "SwiftProtobuf", package: "swift-protobuf"),
      ]),
    .testTarget(
      name: "WorkspaceTests",
      dependencies: [
        "OpenHealthEMR", "ChartKit", .product(name: "ImagingViewerUI", package: "OpenHealthViewer"),
        .product(name: "ViewerKit", package: "OpenHealthViewer"),
      ]),
    .testTarget(name: "ChartKitTests", dependencies: ["ChartKit"]),
  ])
