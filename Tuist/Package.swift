// swift-tools-version: 6.2
import Foundation
import PackageDescription

// The dependencies of RuntimeViewer-Tuist.xcworkspace, the development-only Tuist workspace
// (Documentations/Guides/TuistDevelopment.md). The four local packages are declared by path, so
// their own Package.swift files stay the only definition of their targets and dependencies.

// The local dependency mode (`./TuistScript.sh <command> --local-dependencies`): the upstream
// libraries RuntimeViewer-Local.xcworkspace takes from beside the checkout are declared by path as
// well. The script names them in TUIST_LOCAL_UPSTREAM_PACKAGES and the directory holding them in
// TUIST_LOCAL_UPSTREAM_CHECKOUTS; a path package's identity is its directory's name. SwiftPM lets a
// root's path dependency stand in for every other declaration of the same package in the graph —
// the URLs in RuntimeViewerCore's manifest and in the libraries' own manifests included — so the
// libraries build from those checkouts, uncommitted edits and all. Without the two variables nothing
// here changes.
let processEnvironment = ProcessInfo.processInfo.environment
let localUpstreamCheckoutsDirectory = processEnvironment["TUIST_LOCAL_UPSTREAM_CHECKOUTS"] ?? ""
let localUpstreamPackageNames = (processEnvironment["TUIST_LOCAL_UPSTREAM_PACKAGES"] ?? "")
    .split(separator: ",").map(String.init)
// Qualified: Tuist evaluates this file with ProjectDescription imported too, which has a Package of
// its own.
let localUpstreamDependencies: [PackageDescription.Package.Dependency] = localUpstreamCheckoutsDirectory.isEmpty
    ? []
    : localUpstreamPackageNames.map { packageName in .package(path: "\(localUpstreamCheckoutsDirectory)/\(packageName)") }

#if TUIST
    import ProjectDescription
    import ProjectDescriptionHelpers

    // Tuist suppresses warnings in every package; Xcode does so for remote packages only, so the
    // local packages' targets get theirs back. In the local dependency mode the upstream libraries'
    // targets do too, as they do in RuntimeViewer-Local.xcworkspace; the script reads their names from
    // the libraries' manifests (TUIST_LOCAL_UPSTREAM_TARGETS).
    let localUpstreamTargetNames = (processEnvironment["TUIST_LOCAL_UPSTREAM_TARGETS"] ?? "")
        .split(separator: ",").map(String.init)

    // In the Debug configurations the third-party packages build optimized and whole-module, as
    // RunScript.sh builds them through Configurations/OptimizedDependencies.xcconfig, while the local
    // packages' targets and their tests keep what the Debug configurations give them, so that they can
    // be debugged. In the local dependency mode the upstream libraries count as third-party packages
    // too, and those edited often compile incrementally, as RunScript.sh has them, so that an edit to
    // one does not recompile the whole library with -O: Configurations/IncrementalLocalDependencies.txt
    // lists them, and the script hands their targets' names over in TUIST_INCREMENTAL_UPSTREAM_TARGETS.
    // TUIST_UNOPTIMIZED_DEPENDENCIES=1 builds the third-party packages unoptimized and incrementally,
    // to step into them in lldb (proposal optimized-debug-dependencies).
    //
    // The packages' optimization is set on their projects (`baseSettings` below). Tuist's recommended
    // default settings also put SWIFT_OPTIMIZATION_LEVEL and SWIFT_COMPILATION_MODE on every package
    // target, -Onone and incremental in Debug, which would outrank the project's; so a third-party
    // target leaves both out (`thirdPartyDefaultSettings`) and the projects state them for all three
    // configurations. A target with an entry in `targetSettings` takes that entry's default settings
    // instead of the base ones, so a third-party target given an entry goes through
    // `thirdPartyTargetSettings(base:)`.
    let optimizesDependencies = processEnvironment["TUIST_UNOPTIMIZED_DEPENDENCIES"] != "1"
    let thirdPartyDefaultSettings: DefaultSettings = .recommended(excluding: ["SWIFT_OPTIMIZATION_LEVEL", "SWIFT_COMPILATION_MODE"])
    func thirdPartyTargetSettings(base: SettingsDictionary) -> Settings {
        .settings(base: base, defaultSettings: thirdPartyDefaultSettings)
    }
    let pointerAuthenticationSettings: SettingsDictionary = ["ENABLE_POINTER_AUTHENTICATION": "YES"]
    let dependencyDebugSettings: SettingsDictionary = optimizesDependencies
        ? ["SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule", "GCC_OPTIMIZATION_LEVEL": "s", "ENABLE_TESTABILITY": "NO"]
        : ["SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_COMPILATION_MODE": "singlefile"]
    let dependencyReleaseSettings: SettingsDictionary = ["SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule"]
    let incrementalUpstreamTargetNames = Set(
        (processEnvironment["TUIST_INCREMENTAL_UPSTREAM_TARGETS"] ?? "").split(separator: ",").map(String.init)
    )
    // A target of an upstream library edited often, in the local dependency mode: a third-party target
    // compiled incrementally.
    func incrementalUpstreamTargetSettings(base: SettingsDictionary) -> Settings {
        .settings(
            base: base,
            configurations: [
                .debug(name: "Debug", settings: ["SWIFT_COMPILATION_MODE": "singlefile"]),
                .debug(name: "Debug-arm64e", settings: ["SWIFT_COMPILATION_MODE": "singlefile"]),
                .release(name: "Release"),
            ],
            defaultSettings: thirdPartyDefaultSettings
        )
    }
    // The deployment targets are the systems that carry the Swift 6.0 runtime, as in
    // Configurations/OptimizedDependencies.xcconfig: a local package target below them emits a back
    // deployment thunk for withTaskGroup and its kin beside the third-party packages' -O ones, and
    // the linker can pair our -Onone thunk code with their smaller context size (proposal
    // debug-concurrency-thunk-deployment-floor).
    let debuggableSettings: SettingsDictionary = [
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "ENABLE_TESTABILITY": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "15.0",
        "IPHONEOS_DEPLOYMENT_TARGET": "18.0",
        "TVOS_DEPLOYMENT_TARGET": "18.0",
        "XROS_DEPLOYMENT_TARGET": "2.0",
    ]
    // A local package target's settings: `base`, and in the Debug configurations what makes it
    // debuggable again. Each configuration also repeats the arm64e setting of `baseSettings` below.
    func localPackageTargetSettings(base: SettingsDictionary) -> Settings {
        guard optimizesDependencies else { return .settings(base: base) }
        return .settings(base: base, configurations: [
            .debug(name: "Debug", settings: debuggableSettings),
            .debug(name: "Debug-arm64e", settings: debuggableSettings.merging(pointerAuthenticationSettings) { $1 }),
            .release(name: "Release", settings: pointerAuthenticationSettings),
        ])
    }

    // swift-issue-reporting's IssueReporting stays -Onone in the Debug configurations, as in
    // Configurations/OptimizedDependencies.xcconfig: the Swift Testing bridge it compiles only with
    // DEBUG crashes Swift 6.4.2's IR generation under -O.
    let unoptimizedDependencyTargets: [String: Settings] = optimizesDependencies
        ? [
            "IssueReporting": .settings(
                configurations: [
                    .debug(name: "Debug", settings: ["SWIFT_OPTIMIZATION_LEVEL": "-Onone"]),
                    .debug(name: "Debug-arm64e", settings: ["SWIFT_OPTIMIZATION_LEVEL": "-Onone"]),
                    .release(name: "Release"),
                ],
                defaultSettings: thirdPartyDefaultSettings
            ),
        ]
        : [:]

    // IDEKit stays testable in the Debug configurations, optimized or not, as in
    // Configurations/OptimizedDependencies.xcconfig: RuntimeViewerAppUITests reads the `package` members
    // of the window's shell through `@testable import IDEKit`.
    let testableDependencyTargets: [String: Settings] = optimizesDependencies
        ? [
            "IDEKit": .settings(
                configurations: [
                    .debug(name: "Debug", settings: ["ENABLE_TESTABILITY": "YES"]),
                    .debug(name: "Debug-arm64e", settings: ["ENABLE_TESTABILITY": "YES"]),
                    .release(name: "Release"),
                ],
                defaultSettings: thirdPartyDefaultSettings
            ),
        ]
        : [:]

    let warningSettings: SettingsDictionary = ["SWIFT_SUPPRESS_WARNINGS": "NO", "GCC_WARN_INHIBIT_ALL_WARNINGS": "NO"]
    let localPackageWarnings: [String: Settings] = Dictionary(
        LocalPackages.sourceTargetNames.map { targetName in (targetName, localPackageTargetSettings(base: warningSettings)) }
            + localUpstreamTargetNames.map { targetName in
                (
                    targetName,
                    incrementalUpstreamTargetNames.contains(targetName)
                        ? incrementalUpstreamTargetSettings(base: warningSettings)
                        : thirdPartyTargetSettings(base: warningSettings)
                )
            },
        uniquingKeysWith: { first, _ in first }
    )

    // Tuist drops a package setting whose only condition is a trait. MachOSwiftSection enables
    // swift-capstone's AARCH64 trait, which defines CAPSTONE_HAS_AARCH64 for both the Swift wrapper
    // and the C library this way. Without it the wrapper does not compile, and the C library would
    // compile but support no architecture at all. `./TuistScript.sh check` looks for any other
    // trait-only definition an enabled trait would need.
    let restatedTraitDefinitions: [String: Settings] = [
        "Capstone": thirdPartyTargetSettings(base: [
            "SWIFT_ACTIVE_COMPILATION_CONDITIONS": ["$(inherited)", "CAPSTONE_HAS_AARCH64"],
            "GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)", "CAPSTONE_HAS_AARCH64=1"],
        ]),
        "Ccapstone": thirdPartyTargetSettings(base: [
            "GCC_PREPROCESSOR_DEFINITIONS": ["$(inherited)", "CAPSTONE_HAS_AARCH64=1"],
        ]),
    ]

    // The local packages' test bundles, which SwiftPM builds differently in two ways:
    // - It links each package target whole, where Tuist links packages as static libraries and the
    //   linker loads only the members something refers to by symbol. Code the runtime looks up by
    //   name then goes missing: RxCocoa's DelegateProxy finds its Objective-C superclass,
    //   _RXDelegateProxy, that way, and realizing any of its subclasses aborts. -ObjC also loads every
    //   member that defines an Objective-C class or category or a Swift type or extension. The app's
    //   targets get the same flag in RuntimeViewerUsingAppKit/Project.swift. A test bundle that links
    //   MachOSwiftSection also loads the two symbol language registrations whole
    //   (SymbolLanguageRegistration in ProjectDescriptionHelpers), which -ObjC leaves out.
    // - It builds a test target for at least the macOS version XCTest and Swift Testing require
    //   (14.0 with Xcode 26 and 27), whatever its package declares; Tuist uses the package's own
    //   minimum, which for RuntimeViewerCore (10.15) leaves its tests without APIs such as Duration.
    //   The other three packages declare macOS 15 already.
    let localTestTargetSettings: [String: Settings] = Dictionary(
        uniqueKeysWithValues: LocalPackages.testTargetNames.flatMap { entry in
            entry.targets.map { targetName in
                let registrationFlags = SymbolLanguageRegistration.testTargetNames.contains(targetName)
                    ? SymbolLanguageRegistration.linkerFlags
                    : []
                // swift-onboardingkit's linker flags stay on its own static target here; see
                // OnBoardingKitLinking in ProjectDescriptionHelpers.
                let onBoardingKitFlags = OnBoardingKitLinking.testTargetNames.contains(targetName)
                    ? OnBoardingKitLinking.linkerFlags
                    : []
                var settings: SettingsDictionary = ["OTHER_LDFLAGS": .array(["$(inherited)", "-ObjC"] + registrationFlags + onBoardingKitFlags)]
                if entry.package == "RuntimeViewerCore" {
                    settings["MACOSX_DEPLOYMENT_TARGET"] = "14.0"
                }
                return (targetName, localPackageTargetSettings(base: settings))
            }
        }
    )

    // Tuist turns every package into ordinary Xcode targets. Each setting below restores something
    // Xcode's own SwiftPM integration, which the native workspaces use, does differently.
    let packageSettings = PackageSettings(
        // AppKit re-exports Apple's private UIFoundation.framework; a static framework of the same
        // name on the search path captures that re-export at link time, and the app's link then
        // misses every AppKit text symbol (NSFont, the attribute names). A product's type reaches its
        // whole in-package closure, so the two Objective-C targets are pinned back by target name: as
        // static libraries their headers go to the shared include/ directory, which the binary cache
        // then packs into both of their XCFrameworks.
        //
        // swift-onboardingkit's Swift target shares its name with Apple's private OnBoardingKit.framework,
        // which its Objective-C target links weakly: as a static framework of that name it is found first
        // on the search path, so the Objective-C target links the Swift one that depends on it, and the
        // cache warm-up fails on the dependency cycle. Same fix, same pin for the Objective-C target.
        productTypes: [
            "UIFoundation": .staticLibrary,
            "UIFoundationAppleInternalObjC": .staticFramework,
            "UIFoundationCarbonInternal": .staticFramework,
            "OnBoardingKit": .staticLibrary,
            "COnBoardingKit": .staticFramework,
        ],
        // A package that declares no limits counts as supporting every platform. Tuist then gives a
        // local package's test target the union of its dependencies' platforms, which includes iOS as
        // soon as RuntimeViewerCore's products are built for the iOS Simulator payload, and rejects
        // every test that also depends on a macOS-only target. Narrowing the products of the three
        // packages only the macOS app uses narrows their tests with them.
        productDestinations: Dictionary(
            uniqueKeysWithValues: LocalPackages.macOSOnlyProductNames.map { productName in (productName, .macOS) }
        ),
        baseSettings: .settings(
            base: [
                // Xcode's own integration copies a package's .strings files without validating them,
                // and KeyboardShortcuts 2.4.0 ships one that does not validate.
                "VALIDATE_STRINGS_FILES_WHILE_COPYING": "NO",
            ],
            // In Debug-arm64e and Release the helper daemon and the macOS payload are arm64e, so the
            // packages they link need that slice too. The native workspaces build a package once for
            // each target that links it, with that target's settings; here a package is one target
            // shared by every dependent, so it builds the extra slice for all of them. The Debug
            // configurations also optimize the packages; the local packages' targets undo that in
            // their own settings (localPackageTargetSettings above).
            configurations: [
                .debug(name: "Debug", settings: dependencyDebugSettings),
                .debug(name: "Debug-arm64e", settings: pointerAuthenticationSettings.merging(dependencyDebugSettings) { $1 }),
                .release(name: "Release", settings: pointerAuthenticationSettings.merging(dependencyReleaseSettings) { $1 }),
            ],
            defaultSettings: thirdPartyDefaultSettings
        ),
        targetSettings: localPackageWarnings
            .merging(restatedTraitDefinitions) { $1 }
            .merging(unoptimizedDependencyTargets) { $1 }
            .merging(testableDependencyTargets) { $1 }
            .merging(localTestTargetSettings) { $1 },
        // Covers every package declared by path, so in the local dependency mode it would map the
        // upstream libraries' tests as well: Tuist rejects MachOSwiftSection's SwiftSectionCommandTests,
        // which depends on an executable target, and wants every product such a test uses declared in
        // this file. That mode therefore goes without the local packages' tests (Workspace.swift
        // leaves their scheme out too).
        includeLocalPackageTestTargets: localUpstreamDependencies.isEmpty
    )
#endif

let package = Package(
    name: "RuntimeViewerTuistDependencies",
    dependencies: [
        // This workspace is an official build, like the Debug, Distribution and Local workspaces that
        // contain RuntimeViewerOfficialBuild: RuntimeViewerCore's SwiftDisassembler trait builds cross
        // references on the private swift-disassembler package, its MachOKernelCache trait builds
        // kernelcache support on the private MachOKernelCache package, and its MachOExclaveKit trait
        // builds ExclaveCore / ExclaveKit support on the private MachOExclaveKit package. The other
        // three packages only forward all official traits to RuntimeViewerCore; they are on for them
        // too so that their tests, which this workspace's test scheme runs, are built the way
        // `swift test --traits ...` builds them. Tuist turns each enabled trait into a compilation
        // condition of the package's targets and links the products a target depends on under an
        // enabled trait.
        .package(path: "../RuntimeViewerCore", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        .package(path: "../RuntimeViewerPackages", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        .package(path: "../RuntimeViewerMCP", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        .package(path: "../RuntimeViewerCommandLine", traits: [.defaults, "SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]),
        // Stands in for swift-syntax in every macro package, as it does as a member of the native
        // workspaces: SwiftPM matches it by package identity.
        .package(path: "../RuntimeViewerPrecompiledLibraries/swift-syntax"),
        // Sparkle, which none of the local packages declares, with the requirement the native project
        // gives it.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.9.1"),
        // LookInsideServer, which the app links. RuntimeViewerPackages declares it for the native
        // workspaces, where that package is a root, but no target of it uses it, and SwiftPM does
        // not resolve such a dependency of a package that is not a root, as that package is here.
        // Always the release: the native workspaces take the LookInside monorepo's local override
        // instead whenever it exists.
        .package(url: "https://github.com/LookInsideApp/LookInside-Release", from: "1.0.1"),
    ] + localUpstreamDependencies
)
