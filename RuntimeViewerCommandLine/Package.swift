// swift-tools-version: 6.2

import PackageDescription
import Foundation

func envEnable(_ key: String, default defaultValue: Bool = false) -> Bool {
    let value = Context.environment[key]
    guard let value else {
        return defaultValue
    }
    if value == "1" {
        return true
    } else if value == "0" {
        return false
    } else {
        return defaultValue
    }
}

let usingLocalDependencies = envEnable("USING_LOCAL_DEPENDENCIES")

extension Package.Dependency {
    enum LocalSearchPath {
        case package(path: String, isRelative: Bool, isEnabled: Bool = usingLocalDependencies, traits: Set<PackageDescription.Package.Dependency.Trait> = [.defaults])
    }

    static func package(local localSearchPaths: LocalSearchPath..., remote: Package.Dependency) -> Package.Dependency {
        let currentFilePath = #filePath
        let isClonedDependency = currentFilePath.contains("/checkouts/") ||
            currentFilePath.contains("/SourcePackages/") ||
            currentFilePath.contains("/.build/")

        if isClonedDependency {
            return remote
        }
        for local in localSearchPaths {
            switch local {
            case .package(let path, let isRelative, let isEnabled, let traits):
                guard isEnabled else { continue }
                let url = if isRelative {
                    URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: #filePath))
                } else {
                    URL(fileURLWithPath: path)
                }

                if FileManager.default.fileExists(atPath: url.path) {
                    return .package(path: url.path, traits: traits)
                }
            }
        }
        return remote
    }
}

let package = Package(
    name: "RuntimeViewerCommandLine",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "RuntimeViewerCommandLineInterface",
            targets: ["RuntimeViewerCommandLineInterface"]
        ),
        .executable(
            name: "runtime-viewer-cli",
            targets: ["runtime-viewer-cli"]
        ),
    ],
    traits: [
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits SwiftDisassembler` here builds cross references;
        // the app's copy of the tool gets the trait from the official workspaces.
        .trait(
            name: "SwiftDisassembler",
            description: "Forwards RuntimeViewerCore's SwiftDisassembler trait, for `swift test --traits SwiftDisassembler`."
        ),
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits MachOKernelCache` here builds kernelcache support;
        // the app's copy of the tool gets the trait from the official workspaces.
        .trait(
            name: "MachOKernelCache",
            description: "Forwards RuntimeViewerCore's MachOKernelCache trait, for `swift test --traits MachOKernelCache`."
        ),
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits MachOExclaveKit` here builds Exclave support;
        // the app's copy of the tool gets the trait from the official workspaces.
        .trait(
            name: "MachOExclaveKit",
            description: "Forwards RuntimeViewerCore's MachOExclaveKit trait, for `swift test --traits MachOExclaveKit`."
        ),
    ],
    dependencies: [
        .package(
            path: "../RuntimeViewerCore",
            traits: [
                .defaults,
                .trait(name: "SwiftDisassembler", condition: .when(traits: ["SwiftDisassembler"])),
                .trait(name: "MachOKernelCache", condition: .when(traits: ["MachOKernelCache"])),
                .trait(name: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
            ]
        ),
        // Engine management (all runtime sources, attach) and the helper
        // client it needs. Only the UI-free products are linked.
        .package(path: "../RuntimeViewerPackages"),
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
        // Same floor as RuntimeViewerPackages, whose `@Dependency` entries the
        // headless host overrides at its entry point.
        .package(url: "https://github.com/pointfreeco/swift-dependencies", from: "1.17.1"),
        // Same floor as RuntimeViewerCore.
        .package(url: "https://github.com/Mx-Iris/FrameworkToolbox", from: "0.21.0"),
        // Test-only: a controllable clock for the host's idle timer.
        .package(url: "https://github.com/pointfreeco/swift-clocks", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "RuntimeViewerCommandLineInterface",
            dependencies: [
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                // `callers`, `callees`, `references`, `symbolicate`: the engine
                // methods and their wire types.
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerEngineManagement", package: "RuntimeViewerPackages"),
                .product(name: "RuntimeViewerHelperClient", package: "RuntimeViewerPackages"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "FoundationToolbox", package: "FrameworkToolbox"),
                .product(name: "Dependencies", package: "swift-dependencies"),
            ]
        ),
        .executableTarget(
            name: "runtime-viewer-cli",
            dependencies: [
                "RuntimeViewerCommandLineInterface",
                // Linked for one call each: `RuntimeInjection.install()` and
                // `RuntimeCrossReferences.install()` at the entry point. Every
                // process that serves an engine makes them, and the resident
                // CLI host serves engines.
                .product(name: "RuntimeViewerInjection", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
            ]
        ),
        .testTarget(
            name: "RuntimeViewerCommandLineTests",
            dependencies: [
                "RuntimeViewerCommandLineInterface",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                // The cross-reference commands' handlers, installed by the
                // tests that run them against the local engine.
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerEngineManagement", package: "RuntimeViewerPackages"),
                .product(name: "RuntimeViewerHelperClient", package: "RuntimeViewerPackages"),
                .product(name: "Clocks", package: "swift-clocks"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
