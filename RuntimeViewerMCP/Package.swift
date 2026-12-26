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
    name: "RuntimeViewerMCP",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "RuntimeViewerMCPBridge",
            targets: ["RuntimeViewerMCPBridge"]
        ),
    ],
    traits: [
        // Off by default. Passed on to RuntimeViewerCore, so that
        // `swift test --traits SwiftDisassembler` here builds cross references,
        // and it gives the tests of the cross-reference tools the
        // swift-disassembler products they import.
        .trait(
            name: "SwiftDisassembler",
            description: "Forwards RuntimeViewerCore's SwiftDisassembler trait, for `swift test --traits SwiftDisassembler`."
        ),
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits MachOKernelCache` here builds kernelcache support.
        .trait(
            name: "MachOKernelCache",
            description: "Forwards RuntimeViewerCore's MachOKernelCache trait, for `swift test --traits MachOKernelCache`."
        ),
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits MachOExclaveKit` here builds Exclave support.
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
        .package(path: "../RuntimeViewerPackages"),
        // 1.10.0 is the first release with `HTTPSSETransport.allowedOrigins`, which keeps web pages
        // off the server (`MCPService.startTransport(on:for:)`).
        .package(url: "https://github.com/Cocoanetics/SwiftMCP", from: "1.10.0", traits: ["Server", "Client", "OpenAPI"]),
        // No target here uses it. The range keeps swift-asn1, which SwiftMCP and MachOKit bring in, below
        // 1.8.0: from there its manifest asks for `-Werror StrictMemorySafety`, which Xcode's old package PIF
        // builder, the one archives and CI use (`-IDEEnableNewPackagePIFBuilder=NO`), passes on beside
        // `-suppress-warnings`, and the compiler rejects the pair.
        // Documentations/ResolvedIssues/2026-12-26-swift-asn1-1-8-breaks-xcode-build.md
        .package(url: "https://github.com/apple/swift-asn1.git", "1.2.0"..<"1.8.0"),
        // Private: only the SwiftDisassembler trait reaches it, the same
        // dependency RuntimeViewerCore declares.
        .package(
            local: .package(
                path: "../../swift-disassembler",
                isRelative: true
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/swift-disassembler",
                branch: "main"
            )
        ),
    ],
    targets: [
        .target(
            name: "RuntimeViewerMCPBridge",
            dependencies: [
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                // The Callers, Callees, TypeReferences, Symbolicate, Functions and Disassemble tools.
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerAppCore", package: "RuntimeViewerPackages"),
                .product(name: "RuntimeViewerSettings", package: "RuntimeViewerPackages"),
                .product(name: "SwiftMCP", package: "SwiftMCP"),
            ]
        ),
        .testTarget(
            name: "RuntimeViewerMCPBridgeTests",
            dependencies: [
                "RuntimeViewerMCPBridge",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerAppCore", package: "RuntimeViewerPackages"),
                // MCPCrossReferenceToolTests builds its fixtures from them.
                .product(name: "CrossReferenceAnalysis", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
                .product(name: "AnnotatedDisassembly", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
