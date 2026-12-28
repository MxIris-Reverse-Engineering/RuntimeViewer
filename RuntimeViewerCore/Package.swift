// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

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

let appkitPlatforms: [Platform] = [.macOS]

let uikitPlatforms: [Platform] = [.iOS, .tvOS, .visionOS, .macCatalyst, .watchOS]

let package = Package(
    name: "RuntimeViewerCore",
    platforms: [
        .macOS(.v10_15), .iOS(.v13), .macCatalyst(.v13), .watchOS(.v6), .tvOS(.v13), .visionOS(.v1),
    ],
    products: [
        .library(
            name: "RuntimeViewerCore",
            targets: ["RuntimeViewerCore"],
        ),
        .library(
            name: "RuntimeViewerCommunication",
            targets: ["RuntimeViewerCommunication"],
        ),
        .library(
            name: "RuntimeViewerUtilities",
            targets: ["RuntimeViewerUtilities"],
        ),
        // Process injection, as a RuntimeEngine command extension. Separate
        // from `RuntimeViewerCore` because injecting needs MachInjector on iOS
        // and the privileged helper daemon on macOS, while Core also builds for
        // watchOS, tvOS and visionOS, where neither exists. In this package
        // rather than `RuntimeViewerPackages` because the injected payload
        // links it and deploys to iOS 15 / macOS 10.15, below that package's
        // floor of macOS 15 / iOS 18.
        .library(
            name: "RuntimeViewerInjection",
            targets: ["RuntimeViewerInjection"],
        ),
        // Cross references read from machine code, as a RuntimeEngine command
        // extension. Separate from `RuntimeViewerCore` for the same reason as
        // `RuntimeViewerInjection`: Core knows nothing of the commands, and
        // the injected payload links it too.
        .library(
            name: "RuntimeViewerCrossReferences",
            targets: ["RuntimeViewerCrossReferences"],
        ),
        // The privileged helper daemon's entry point: the helper server and the
        // services it mounts. In this package because it is the one that
        // declares swift-helper-service and swift-injection-peer, so their
        // version floors and local candidates are kept in one manifest; the
        // daemon links nothing else of RuntimeViewerPackages.
        .library(
            name: "RuntimeViewerService",
            targets: ["RuntimeViewerService"],
        ),
    ],
    traits: [
        // Off by default, so that the public sources resolve and build without
        // the private swift-disassembler package. The official workspaces turn
        // it on through the RuntimeViewerOfficialBuild package; package tests
        // take it with `--traits SwiftDisassembler`.
        .trait(
            name: "SwiftDisassembler",
            description: "Builds cross references on the private swift-disassembler package. Only official builds enable it."
        ),
        // Off by default, so that the public sources resolve and build without
        // the private MachOKernelCache package. The official workspaces turn
        // it on through the RuntimeViewerOfficialBuild package; package tests
        // take it with `--traits MachOKernelCache`.
        .trait(
            name: "MachOKernelCache",
            description: "Builds kernelcache unpacking and IOKit C++ analysis on the private MachOKernelCache package. Only official builds enable it."
        ),
        // Off by default, so that the public sources resolve and build without
        // the private MachOExclaveKit package. The official workspaces turn
        // it on through the RuntimeViewerOfficialBuild package; package tests
        // take it with `--traits MachOExclaveKit`.
        .trait(
            name: "MachOExclaveKit",
            description: "Builds ExclaveCore bundle unpacking and ExclaveKit shared cache support on the private MachOExclaveKit package. Only official builds enable it."
        ),
    ],
    dependencies: [
        .package(
            local: .package(
                path: "../../MachOKit",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOKit",
                branch: "next"
            ),
        ),
        // MachODependencies, which RuntimeViewerCore imports, moved here from
        // MachOSwiftSection in 2.0.0. The package has no `next` branch, so it is
        // taken by version. 3.12.0 is the first release that marks the C++
        // method names another package inferred (`isNameInferred`), which the
        // interface of a kernel without symbols says in its header (proposal
        // kernel-cplusplus-names). 3.10.0 adds section-based `__chain_fixups` and
        // cross-BSS relative offset resolution for ExclaveCore compartments
        // (MachOKitExtensions proposal 0010, RuntimeViewer proposal exclave-support).
        // 3.9.0 adds high-half kernel address handling,
        // `FilesetImageLocator`, `.filesetImage` cache keys, and the
        // `CPlusPlusClassProviderRegistry` extension point for non-RTTI kernel
        // C++ recovery (proposal 0138). 3.8.0 is the release MachOSwiftSection's next
        // requires: it freezes a swept symbol table's offset index into the
        // flat `SymbolRowOffsetTable` and keeps a single-row symbol table in
        // one allocation, which MachOSwiftSection's compact symbol index reads
        // (proposal 0127). 3.7.2 answers the slots an `LC_DYLD_INFO` rebase
        // stream rebases. 3.7.0 added `DependencyTraversal.directAndReexported`, which
        // its accessor-thunk reader looks bound names up through, and 3.7.1
        // reads the lazy-bind stream of an `LC_DYLD_INFO` file, without which
        // every stub of a binary linked for macOS 11 or earlier stays unnamed.
        // 3.6.0 brought `MachODisassembly`; swift-disassembler, which reads
        // machine code for the cross references, needs 3.8.0 as well. 3.4.0 was
        // the first release that records the
        // functions whose address is taken (`recordsFunctionAddressReferences`)
        // and reads a reference slot whose address is built as that slot, which
        // MachOSwiftSection 0.28.0's cross references need; MachOObjCSection
        // 0.10.102 misses selector references on anything earlier. 3.3.0 was
        // the first release that says where a C++ signature spells each named
        // type (`parameterTypeReferences`), which the C++ interface prints as
        // class names, and that files an
        // Objective-C method's locals under a function scope — before it
        // QuartzCore listed `-[CAMetalDrawable texture]` as a namespace.
        // 3.2.1 left indirect symbol-table entries (`N_INDR`) out of the
        // symbol index; `CPlusPlusClassIndexStore`, the C++ classes, vtables
        // and slot names, came in 3.1.0, and `CPlusPlusSymbolIndexStore`, the
        // scope tree, in 3.0.0.
        .package(
            local: .package(
                path: "../../MachOKitExtensions",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOKitExtensions",
                from: "3.12.0"
            ),
        ),
        .package(
            local: .package(
                path: "../../MachOObjCSection",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOObjCSection",
                branch: "next"
            ),
        ),
        .package(
            local: .package(
                path: "../../MachOSwiftSection",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOSwiftSection",
                branch: "next"
            ),
        ),
        // Resolves `__C` types to their module and Swift name, and gives the Objective-C
        // headers the SDK's NS_SWIFT_NAME / NS_REFINED_FOR_SWIFT, from the SDK of the
        // active developer directory (proposal swift-type-indexing-package). Its sources
        // are all macOS-only. 0.2.0 is the release MachOSwiftSection 0.28.0 requires: it
        // holds the whole `TypeIndexing` product and answers which module declares a Swift
        // type the SDK moved (`@_originallyDefinedIn`). 0.1.1 closes each generated
        // interface once it is read and generates two at a time; with 0.1.0 each service's
        // SourceKitService grew to tens of GB.
        .package(
            local: .package(
                path: "../../swift-type-indexing",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/swift-type-indexing",
                from: "0.2.0"
            ),
        ),
        .package(
            local: .package(
                path: "../../swift-semantic-string",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/swift-semantic-string",
                branch: "next"
            ),
        ),
        .package(
            local: .package(
                path: "../../swift-demangling",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/swift-demangling",
                branch: "next"
            ),
        ),
        // `CrossReferenceAnalysis`, which moved here out of
        // MachOSwiftSection; private, so only the `SwiftDisassembler`
        // trait reaches it, and SwiftPM resolves it for no other build. Follows
        // `main` until its first tag. It declares targets of the names the
        // removed MachOSwiftSection modules had, so it needs a MachOSwiftSection
        // `next` from after their removal.
        .package(
            local: .package(
                path: "../../swift-disassembler",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/swift-disassembler",
                branch: "main"
            ),
        ),
        // Apple kernelcache container unpacking, host Preboot discovery, and
        // non-RTTI IOKit C++ analysis; private, so only the `MachOKernelCache`
        // trait reaches it, and SwiftPM resolves it for no other build. Follows
        // `main` until its first tag.
        .package(
            local: .package(
                path: "../../MachOKernelCache",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOKernelCache",
                branch: "main"
            ),
        ),
        // Apple ExclaveCore bundle unpacking and ExclaveKit shared cache
        // support; private, so only the `MachOExclaveKit` trait reaches it, and
        // SwiftPM resolves it for no other build. Follows `main` until its first
        // tag.
        .package(
            local: .package(
                path: "../../MachOExclaveKit",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOExclaveKit",
                branch: "main"
            ),
        ),
        // The tree of images, what each part of it is, and how each kind is drawn. Machina has it as well.
        // From the local checkout until its first release.
        .package(
            local: .package(
                path: "../../MachOImageTree",
                isRelative: true,
                isEnabled: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachOImageTree",
                from: "0.1.0"
            ),
        ),
        .package(
            url: "https://github.com/MxIris-Library-Forks/Semaphore",
            from: "0.1.1",
        ),
        .package(
            url: "https://github.com/apple/swift-collections",
            from: "1.6.0",
        ),
        // A floor, not an exact pin. The exact pin went in after FrameworkToolbox 0.10.0 made its one
        // dynamic product, ObjCRuntimeToolbox, depend on OSToolbox: Xcode then built OSToolbox and
        // FrameworkToolbox as dynamic frameworks, and the helper daemon, which has no run path to the
        // app's Frameworks directory, crashed in dyld. 0.11.0 made ObjCRuntimeToolbox macro-only again,
        // and FrameworkToolbox's PackageTopologyGuardTests keep it that way. A release build's embedded
        // executables still must not link an @rpath toolbox framework other than ObjCRuntimeToolbox
        // (`otool -L`). 0.21.0 is the first release with LogCategory(_:prefixesMessages:), which the log
        // categories that name themselves in front of each message use. 0.16.0 was the first whose
        // @FrameworkToolboxExtension works out by itself whether the extended protocol is class-bound.
        // SwiftDeclaration.Definition's extension relies on it: with an older release its generated `box`
        // setter assigns `self`, and the compiler crashes in SILGen.
        .package(
            url: "https://github.com/Mx-Iris/FrameworkToolbox",
            from: "0.21.0",
        ),
        .package(
            local: .package(
                path: "../../../../Personal/Library/macOS/swift-helper-service",
                isRelative: true,
            ),
            .package(
                path: "../../swift-helper-service",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/swift-helper-service",
                from: "0.4.0",
            ),
        ),
        // HelperPeer and the injected-endpoint registry, which swift-helper-service
        // 0.4.0 moved out to this package under the same module names. The local
        // candidates mirror swift-helper-service's: this package's own manifest
        // takes swift-helper-service from its sibling checkout when local
        // dependencies are on, and SwiftPM rejects one package identity reached
        // through both a path and a URL.
        .package(
            local: .package(
                path: "../../../../Personal/Library/macOS/swift-injection-peer",
                isRelative: true,
            ),
            .package(
                path: "../../swift-injection-peer",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/swift-injection-peer",
                from: "0.1.0",
            ),
        ),
        // Direct dependency for the XPC-service connection pair, also
        // resolved transitively through swift-helper-service. 0.5.106 is the
        // first release with connections to an instance of an embedded
        // service of their own, which each file runs in, and with
        // listener handlers that reach connections accepted before them.
        .package(
            url: "https://github.com/MxIris-macOS-Library-Forks/SwiftyXPC",
            from: "0.5.106",
        ),
        .package(
            url: "https://github.com/gohanlon/swift-memberwise-init-macro",
            from: "0.6.0",
        ),
        .package(
            url: "https://github.com/SwiftyLab/MetaCodable",
            from: "1.6.0",
        ),
        .package(
            url: "https://github.com/MxIris-Library-Forks/swift-mobile-gestalt",
            from: "0.5.0",
        ),
    ],
    targets: [
        .target(
            name: "RuntimeViewerObjC",
        ),
        .target(
            name: "RuntimeViewerCore",
            dependencies: [
                "RuntimeViewerObjC",
                "RuntimeViewerCommunication",
                .product(name: "MachOKit", package: "MachOKit"),
                .product(name: "MachOObjCSection", package: "MachOObjCSection"),
                .product(name: "ObjCDeclarationRendering", package: "MachOObjCSection"),
                .product(name: "ObjCIndexing", package: "MachOObjCSection"),
                .product(name: "ObjCMetadataSource", package: "MachOObjCSection"),
                .product(name: "ObjCInterface", package: "MachOObjCSection"),
                .product(name: "MachOSwiftSection", package: "MachOSwiftSection"),
                .product(name: "Demangling", package: "swift-demangling"),
                .product(name: "OutputTransformer", package: "swift-semantic-string"),
                .product(name: "ObjCOutputTransformer", package: "MachOObjCSection"),
                .product(name: "SwiftOutputTransformer", package: "MachOSwiftSection"),
                .product(name: "SwiftObjCInterop", package: "MachOSwiftSection"),
                .product(name: "SwiftDeclaration", package: "MachOSwiftSection"),
                .product(name: "SwiftDeclarationRendering", package: "MachOSwiftSection"),
                .product(name: "SwiftIndexing", package: "MachOSwiftSection"),
                .product(name: "MachODependencies", package: "MachOKitExtensions"),
                .product(name: "CPlusPlusSymbols", package: "MachOKitExtensions"),
                .product(name: "MachOImageTree", package: "MachOImageTree"),
                .product(name: "MachOKernelCache", package: "MachOKernelCache", condition: .when(traits: ["MachOKernelCache"])),
                .product(name: "MachOExclaveKit", package: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
                .product(name: "SwiftPrinting", package: "MachOSwiftSection"),
                .product(name: "SwiftSpecialization", package: "MachOSwiftSection"),
                .product(name: "TypeRelationships", package: "MachOSwiftSection"),
                .product(name: "SwiftInterface", package: "MachOSwiftSection"),
                .product(name: "SwiftPrivateDiscriminators", package: "MachOSwiftSection"),
                .product(name: "TypeIndexing", package: "swift-type-indexing", condition: .when(platforms: [.macOS])),
                .product(name: "ObjCTypeIndexing", package: "MachOObjCSection", condition: .when(platforms: [.macOS])),
                .product(name: "SwiftTypeNameResolution", package: "MachOSwiftSection", condition: .when(platforms: [.macOS])),
                .product(name: "MetaCodable", package: "MetaCodable"),
                .product(name: "MemberwiseInit", package: "swift-memberwise-init-macro"),
                .product(name: "Semaphore", package: "Semaphore"),
                .product(name: "DequeModule", package: "swift-collections"),
            ],
            swiftSettings: [
                .internalImportsByDefault,
                .immutableWeakCaptures,
            ],
        ),
        .target(
            name: "RuntimeViewerCommunication",
            dependencies: [
                "RuntimeViewerUtilities",
                .product(name: "HelperCommunication", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "HelperPeer", package: "swift-injection-peer", condition: .when(platforms: appkitPlatforms)),
                .product(name: "HelperClient", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "ApplicationsServiceInterface", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "FilesServiceInterface", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "InjectionServiceInterface", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "InjectedEndpointRegistryServiceInterface", package: "swift-injection-peer", condition: .when(platforms: appkitPlatforms)),
                .product(name: "SwiftyXPC", package: "SwiftyXPC", condition: .when(platforms: appkitPlatforms)),
                .product(name: "Semaphore", package: "Semaphore"),
                .product(name: "FoundationToolbox", package: "FrameworkToolbox"),
            ],
            swiftSettings: [
                .internalImportsByDefault,
                .immutableWeakCaptures,
            ],
        ),
        .target(
            name: "RuntimeViewerInjection",
            dependencies: [
                "RuntimeViewerCore",
                "RuntimeViewerCommunication",
                .product(name: "FoundationToolbox", package: "FrameworkToolbox"),
            ],
            swiftSettings: [
                .internalImportsByDefault,
                .immutableWeakCaptures,
            ],
        ),
        .target(
            name: "RuntimeViewerCrossReferences",
            dependencies: [
                "RuntimeViewerCore",
                // The analysis layer (`Analysis/`), compiled only with the trait.
                .product(name: "CrossReferenceAnalysis", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
                .product(name: "Demangling", package: "swift-demangling"),
                .product(name: "FoundationToolbox", package: "FrameworkToolbox"),
            ],
            swiftSettings: [
                .internalImportsByDefault,
                .immutableWeakCaptures,
            ],
        ),
        .target(
            name: "RuntimeViewerService",
            dependencies: [
                "RuntimeViewerCommunication",
                .product(name: "HelperCommunication", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "HelperService", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "HelperServer", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "ApplicationsServiceImplementation", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "FilesServiceImplementation", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "InjectionServiceImplementation", package: "swift-helper-service", condition: .when(platforms: appkitPlatforms)),
                .product(name: "InjectedEndpointRegistryServiceImplementation", package: "swift-injection-peer", condition: .when(platforms: appkitPlatforms)),
            ],
            swiftSettings: [
                .internalImportsByDefault,
                .immutableWeakCaptures,
            ],
        ),
        .target(
            name: "RuntimeViewerUtilities",
            dependencies: [
                "RuntimeViewerObjC",
                .product(name: "SwiftMobileGestalt", package: "swift-mobile-gestalt"),
            ],
        ),
        .testTarget(
            name: "RuntimeViewerCoreTests",
            dependencies: [
                "RuntimeViewerCore",
                "RuntimeViewerCommunication",
                .product(name: "MachOKernelCache", package: "MachOKernelCache", condition: .when(traits: ["MachOKernelCache"])),
                .product(name: "MachOExclaveKit", package: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
                .product(name: "MachOExclaveKitTestingSupport", package: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
                .product(name: "OutputTransformer", package: "swift-semantic-string"),
                .product(name: "ObjCOutputTransformer", package: "MachOObjCSection"),
                .product(name: "SwiftOutputTransformer", package: "MachOSwiftSection"),
            ],
        ),
        .testTarget(
            name: "RuntimeViewerCommunicationTests",
            dependencies: [
                "RuntimeViewerCommunication",
            ],
        ),
        .testTarget(
            name: "RuntimeViewerInjectionTests",
            dependencies: [
                "RuntimeViewerInjection",
                "RuntimeViewerCore",
                "RuntimeViewerCommunication",
            ],
        ),
        .testTarget(
            name: "RuntimeViewerCrossReferencesTests",
            dependencies: [
                "RuntimeViewerCrossReferences",
                "RuntimeViewerCore",
                "RuntimeViewerCommunication",
                .product(name: "CrossReferenceAnalysis", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
            ],
        ),
    ],
    swiftLanguageModes: [.v5],
)

extension SwiftSetting {
    static let existentialAny: Self = .enableUpcomingFeature("ExistentialAny") // SE-0335, Swift 5.6,  SwiftPM 5.8+
    static let internalImportsByDefault: Self = .enableUpcomingFeature("InternalImportsByDefault") // SE-0409, Swift 6.0,  SwiftPM 6.0+
    static let memberImportVisibility: Self = .enableUpcomingFeature("MemberImportVisibility") // SE-0444, Swift 6.1,  SwiftPM 6.1+
    static let inferIsolatedConformances: Self = .enableUpcomingFeature("InferIsolatedConformances") // SE-0470, Swift 6.2,  SwiftPM 6.2+
    static let nonisolatedNonsendingByDefault: Self = .enableUpcomingFeature("NonisolatedNonsendingByDefault") // SE-0461, Swift 6.2,  SwiftPM 6.2+
    static let immutableWeakCaptures: Self = .enableUpcomingFeature("ImmutableWeakCaptures") // SE-0481, Swift 6.2,  SwiftPM 6.2+
}

// NOTE: This branch intentionally diverges from main in this manifest so that
// SwiftPM's content-hash-keyed manifest cache cannot serve an evaluation made
// in the main checkout (where relative local-dependency candidates resolve to
// sibling checkouts) to builds running in this worktree, or vice versa.
