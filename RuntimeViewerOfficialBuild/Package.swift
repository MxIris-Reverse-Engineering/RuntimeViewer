// swift-tools-version: 6.2

import PackageDescription

// The official workspaces (Debug, Distribution, Local) contain this package and
// RuntimeViewer.xcworkspace does not. Its one job is to turn the official build
// traits on: RuntimeViewerCore's SwiftDisassembler (cross references on the
// private swift-disassembler package), MachOKernelCache (Apple kernelcache and
// non-RTTI IOKit C++ support on the private MachOKernelCache package), and
// MachOExclaveKit (Apple ExclaveCore bundle unpacking and ExclaveKit shared
// cache support on the private MachOExclaveKit package), and the matching
// traits the other three local packages forward to it, which their tests check
// against RuntimeViewerCore's. Traits merge across the graph, so every target
// in the workspace then builds with all official features. In a workspace the
// three packages are roots, whose own traits stay off unless a package
// depending on them turns them on, as this one does. Nothing links its product,
// and the platforms only have to be no lower than the packages it depends on.
let package = Package(
    name: "RuntimeViewerOfficialBuild",
    platforms: [
        .macOS(.v15), .iOS(.v18), .macCatalyst(.v18), .watchOS(.v6), .tvOS(.v18), .visionOS(.v2),
    ],
    products: [
        .library(
            name: "RuntimeViewerOfficialBuild",
            targets: ["RuntimeViewerOfficialBuild"],
        ),
    ],
    dependencies: [
        .package(path: "../RuntimeViewerCore", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        .package(path: "../RuntimeViewerPackages", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        .package(path: "../RuntimeViewerMCP", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        .package(path: "../RuntimeViewerCommandLine", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
    ],
    targets: [
        .target(
            name: "RuntimeViewerOfficialBuild",
            dependencies: [
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(
                    name: "RuntimeViewerArchitectures",
                    package: "RuntimeViewerPackages",
                    condition: .when(platforms: [.macOS, .iOS, .macCatalyst, .tvOS, .visionOS])
                ),
                .product(name: "RuntimeViewerMCPBridge", package: "RuntimeViewerMCP", condition: .when(platforms: [.macOS])),
                .product(name: "RuntimeViewerCommandLineInterface", package: "RuntimeViewerCommandLine", condition: .when(platforms: [.macOS])),
            ],
        ),
    ],
    swiftLanguageModes: [.v5],
)
