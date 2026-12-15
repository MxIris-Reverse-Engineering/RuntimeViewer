// swift-tools-version: 6.2

import PackageDescription

// The official workspaces (Debug, Distribution, Local) contain this package and
// RuntimeViewer.xcworkspace does not. Its one job is to turn RuntimeViewerCore's
// SwiftDisassembler trait on; traits merge across the graph, so every target in
// the workspace then links RuntimeViewerCore with cross references, which come
// from the private swift-disassembler package. Nothing links its product.
let package = Package(
    name: "RuntimeViewerOfficialBuild",
    platforms: [
        .macOS(.v10_15), .iOS(.v13), .macCatalyst(.v13), .watchOS(.v6), .tvOS(.v13), .visionOS(.v1),
    ],
    products: [
        .library(
            name: "RuntimeViewerOfficialBuild",
            targets: ["RuntimeViewerOfficialBuild"],
        ),
    ],
    dependencies: [
        .package(path: "../RuntimeViewerCore", traits: [.defaults, "SwiftDisassembler"]),
    ],
    targets: [
        .target(
            name: "RuntimeViewerOfficialBuild",
            dependencies: [
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
            ],
        ),
    ],
    swiftLanguageModes: [.v5],
)
