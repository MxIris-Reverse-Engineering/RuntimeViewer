import ProjectDescription

// The targets of the four local packages, which the development cache profile keeps as source while
// every other third-party dependency comes out of the binary cache. Cache-profile exceptions match
// target names exactly, and this manifest cannot import ProjectDescriptionHelpers, so the list is
// written out here as well as in Tuist/ProjectDescriptionHelpers/LocalPackages.swift;
// `./TuistScript.sh check` keeps both in step with the packages' manifests.
let localPackageTargetNames = [
    // RuntimeViewerCore
    "RuntimeViewerObjC",
    "RuntimeViewerCore",
    "RuntimeViewerCommunication",
    "RuntimeViewerInjection",
    "RuntimeViewerCrossReferences",
    "RuntimeViewerUtilities",
    "RuntimeViewerService",
    // RuntimeViewerPackages
    "RuntimeViewerArchitectures",
    "RuntimeViewerUI",
    "RuntimeViewerSettings",
    "RuntimeViewerSettingsUI",
    "RuntimeViewerSimulatorInstaller",
    "RuntimeViewerApplication",
    "RuntimeViewerAppCore",
    "RuntimeViewerAppUI",
    "RuntimeViewerServiceHelper",
    "RuntimeViewerHelperClient",
    "RuntimeViewerDeviceInjection",
    "RuntimeViewerProcessEnumerationSupport",
    "RuntimeViewerRunningBoardSupport",
    "RuntimeViewerCatalystExtensions",
    "RuntimeViewerEngineManagement",
    "RuntimeViewerAppTestingSupport",
    "RuntimeViewerPackages_RuntimeViewerAppUI",
    "RuntimeViewerPackages_RuntimeViewerSettingsUI",
    // RuntimeViewerMCP
    "RuntimeViewerMCPBridge",
    // RuntimeViewerCommandLine
    "RuntimeViewerCommandLineInterface",
]

// The library and macro targets of eight third-party packages that change often alongside this
// repository — MachOKitExtensions, MachOKernelCache, MachOExclaveKit, MachOObjCSection,
// MachOSwiftSection, swift-disassembler, swift-semantic-string and swift-type-indexing —
// which the profile keeps as source as well, so moving one of their pins never sends the binary cache
// to be warmed again, and their sources stay in the workspace. No other third-party package depends
// on them, so the rest of the cache is unaffected. Names match every package's targets alike, so
// `./TuistScript.sh check` (SOURCE_DEPENDENCIES there) also keeps this list in step with the eight
// packages' manifests and reports a name another dependency's target shares.
let sourceDependencyTargetNames = [
    // MachOKitExtensions
    "MachOKitExtensions",
    "MachOReading",
    "MachOResolving",
    "MachOPointers",
    "MachOCaches",
    "MachODependencies",
    "MachOSymbols",
    "MachOBase",
    "MachOFoundation",
    "ARM64InstructionDecoding",
    "MachOAddressResolution",
    "MachOCodeReferences",
    "MachODisassembly",
    "CPlusPlusDemangling",
    "CPlusPlusSymbols",
    "CPlusPlusSymbolsFixture",
    "MachOFixtureSupport",
    "MachOTestingSupport",
    // MachOKernelCache, which provides Apple kernelcache unpacking, host Preboot discovery, and
    // non-RTTI IOKit C++ analysis. Private: Tuist/Package.swift turns RuntimeViewerCore's
    // MachOKernelCache trait on, as the official native workspaces do.
    "MachOKernelCacheAutoRegistration",
    "MachOKernelCache",
    "MachOKernelCacheTestingSupport",
    // MachOExclaveKit, which provides Apple ExclaveCore bundle unpacking and ExclaveKit shared
    // cache support. Private: Tuist/Package.swift turns RuntimeViewerCore's MachOExclaveKit trait
    // on, as the official native workspaces do.
    "MachOExclaveKit",
    "MachOExclaveKitTestingSupport",
    // MachOObjCSection
    "MachOObjCSection",
    "MachOObjCSectionC",
    "ObjCCodeReferences",
    "ObjCMetadataSource",
    "ObjCDeclarationRendering",
    "ObjCIndexing",
    "ObjCOutputTransformer",
    "ObjCDiffing",
    "ObjCInterface",
    "ObjCTypeIndexing",
    // MachOSwiftSection
    "SwiftSectionUtilities",
    "SwiftOutputTransformer",
    "SwiftSymbols",
    "SwiftSymbolsRegistration",
    "MachOSwiftSectionC",
    "MachOSwiftSection",
    "SwiftInspection",
    "SwiftObjCInterop",
    "SwiftLayout",
    "SwiftDeclarationRendering",
    "SwiftThunkAnalysis",
    "SwiftDump",
    "SwiftDeclaration",
    "SwiftAttributeInference",
    "SwiftDiffing",
    "SwiftIndexing",
    "SwiftPrivateDiscriminators",
    "SwiftPrinting",
    "SwiftSpecialization",
    "TypeRelationships",
    "SwiftInterface",
    "SwiftTypeNameResolution",
    "SwiftSectionKit",
    "SwiftSectionMacros",
    "SwiftSectionFixtureSupport",
    "SwiftSectionTestingSupport",
    "SwiftSectionTestingSupportC",
    // swift-disassembler, which MachOSwiftSection's cross-reference analysis and annotated disassembly
    // moved to (proposal cross-references-official-builds-only). Private: Tuist/Package.swift turns
    // RuntimeViewerCore's SwiftDisassembler trait on, as the official native workspaces do.
    "CrossReferenceCore",
    "DisassemblyCore",
    "Disassembler",
    "UnwindTables",
    "SDKDeclarationArchive",
    "CrossReferenceObjC",
    "CrossReferenceSwift",
    "CrossReferenceAnalysis",
    "AnnotatedDisassembly",
    "SwiftDisassemblerKit",
    "CrossReferenceTestingSupport",
    // swift-semantic-string
    "Semantic",
    "OutputTransformer",
    // swift-type-indexing, which MachOSwiftSection's TypeIndexing target moved to
    // (proposal swift-type-indexing-package)
    "TypeIndexing",
]

// No fullHandle: the binary cache stays on this machine and nothing is uploaded.
let tuist = Tuist(
    project: .tuist(
        cacheOptions: .options(
            profiles: .profiles(
                ["development": .profile(
                    .onlyExternal,
                    except: (localPackageTargetNames + sourceDependencyTargetNames).map { .named($0) }
                )],
                default: "development"
            )
        )
    )
)
