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

struct MxIrisStudioWorkspace: RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    let rawValue: String

    init(rawValue value: String) {
        self.rawValue = value
    }

    init(stringLiteral value: StringLiteralType) {
        self.rawValue = value
    }

    static let forkDirectory: MxIrisStudioWorkspace = "../../../../Fork"

    static let forkLibraryDirectory: MxIrisStudioWorkspace = "../../../../Fork/Library"

    static let personalDirectory: MxIrisStudioWorkspace = "../../../../Personal"

    static let personalLibraryDirectory: MxIrisStudioWorkspace = "../../../../Personal/Library"

    static let personalLibraryMacOSDirectory: MxIrisStudioWorkspace = "../../../../Personal/Library/macOS"

    static let personalLibraryIOSDirectory: MxIrisStudioWorkspace = "../../../../Personal/Library/iOS"

    static let personalLibraryMuiltplePlatfromDirectory: MxIrisStudioWorkspace = "../../../../Personal/Library/Multi"

    var description: String {
        rawValue
    }

    func libraryPath(_ libraryName: String) -> String {
        "\(rawValue)/\(libraryName)"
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
                let url = if isRelative, let resolvedURL = URL(string: path, relativeTo: URL(fileURLWithPath: #filePath)) {
                    resolvedURL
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

let uikitPlatforms: [Platform] = [.iOS, .tvOS, .visionOS]

// The platforms AppKitPlus-Release ships UIKitPlus for: it has no tvOS slice.
let uikitPlusPlatforms: [Platform] = [.iOS, .visionOS]

var sharedSwiftSettings: [SwiftSetting] = []

let uiFoundationTraits: Set<PackageDescription.Package.Dependency.Trait> = ["AppleInternal", "QuickActionBar", "NSAttributedStringBuilder", "Settings", "SystemHUD", "AppKitPlus", "WelcomePanel"]

let package = Package(
    name: "RuntimeViewerPackages",
    platforms: [
        .macOS(.v15), .iOS(.v18), .macCatalyst(.v18), .tvOS(.v18), .visionOS(.v2),
    ],
    products: [
        .library(
            name: "RuntimeViewerUI",
            targets: ["RuntimeViewerUI"],
        ),
        .library(
            name: "RuntimeViewerArchitectures",
            targets: ["RuntimeViewerArchitectures"],
        ),
        .library(
            name: "RuntimeViewerApplication",
            targets: ["RuntimeViewerApplication"],
        ),
        .library(
            name: "RuntimeViewerAppCore",
            targets: ["RuntimeViewerAppCore"],
        ),
        .library(
            name: "RuntimeViewerServiceHelper",
            targets: ["RuntimeViewerServiceHelper"],
        ),
        .library(
            name: "RuntimeViewerHelperClient",
            targets: ["RuntimeViewerHelperClient"],
        ),
        .library(
            name: "RuntimeViewerDeviceInjection",
            targets: ["RuntimeViewerDeviceInjection"],
        ),
        .library(
            name: "RuntimeViewerEngineManagement",
            targets: ["RuntimeViewerEngineManagement"],
        ),
        .library(
            name: "RuntimeViewerSettings",
            targets: ["RuntimeViewerSettings"],
        ),
        .library(
            name: "RuntimeViewerSettingsUI",
            targets: ["RuntimeViewerSettingsUI"],
        ),
        .library(
            name: "RuntimeViewerSimulatorInstaller",
            targets: ["RuntimeViewerSimulatorInstaller"],
        ),
        .library(
            name: "RuntimeViewerCatalystExtensions",
            targets: ["RuntimeViewerCatalystExtensions"],
        ),
        // The application layer's test helpers. A product only so that Tuist maps the target: it
        // leaves out a target no product holds, and a test target depending on one then fails to
        // generate. Nothing in the apps links it (Tests/AGENTS.md).
        .library(
            name: "RuntimeViewerAppTestingSupport",
            targets: ["RuntimeViewerAppTestingSupport"],
        ),

    ],
    traits: [
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits SwiftDisassembler` here builds cross references;
        // the apps get the trait from the official workspaces instead.
        .trait(
            name: "SwiftDisassembler",
            description: "Forwards RuntimeViewerCore's SwiftDisassembler trait, for `swift test --traits SwiftDisassembler`."
        ),
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits MachOKernelCache` here builds kernelcache support;
        // the apps get the trait from the official workspaces instead.
        .trait(
            name: "MachOKernelCache",
            description: "Forwards RuntimeViewerCore's MachOKernelCache trait, for `swift test --traits MachOKernelCache`."
        ),
        // Off by default. Only passed on to RuntimeViewerCore, so that
        // `swift test --traits MachOExclaveKit` here builds Exclave support;
        // the apps get the trait from the official workspaces instead.
        .trait(
            name: "MachOExclaveKit",
            description: "Forwards RuntimeViewerCore's MachOExclaveKit trait, for `swift test --traits MachOExclaveKit`."
        ),
    ],
    dependencies: [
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
            path: "../RuntimeViewerCore",
            traits: [
                .defaults,
                .trait(name: "SwiftDisassembler", condition: .when(traits: ["SwiftDisassembler"])),
                .trait(name: "MachOKernelCache", condition: .when(traits: ["MachOKernelCache"])),
                .trait(name: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
            ],
        ),
        
        .package(
            local: .package(
                path: "../../UIFoundation",
                isRelative: true,
                traits: uiFoundationTraits,
            ),
            .package(
                path: MxIrisStudioWorkspace.personalLibraryMuiltplePlatfromDirectory.libraryPath("UIFoundation"),
                isRelative: true,
                traits: uiFoundationTraits,
            ),
            // 0.56.0 is the first release with the widgets RuntimeViewer used to keep its own copies of,
            // 0.56.1 the first of those whose settings pages build for iOS, 0.56.2 the first whose navigator
            // lists scrolled to their end are still there after another tab was up.
            remote: .package(
                url: "https://github.com/Mx-Iris/UIFoundation",
                from: "0.56.2",
                traits: uiFoundationTraits,
            ),
        ),

        // The coordinators of both platforms.
        .package(
            remote: .package(
                url: "https://github.com/Mx-Iris/swift-coordinator",
                .upToNextMinor(from: "0.3.0"),
            ),
        ),
        
        // UIKitPlus's types carry the `UI` prefix from 0.29.0 on, and `NSIconRuntimeObjectIconRenderer.swift`
        // names them by it, so the iOS build needs that release or a later one.
        .package(
            remote: .package(
                url: "https://github.com/AppKitSupportProgram/AppKitPlus-Release",
                from: "0.30.0",
            ),
        ),

        // The IDE window shell this app's was taken out into. RuntimeViewerAppCore uses its models
        // (IDEKitCore) on every platform; the views and control adapters (IDEKit) are macOS only.
        // 0.1.2 is the first release whose filter field adapter leaves the field its typing pause: before
        // it, the sidebar lists, Find's results and the reports filtered at every key. 0.1.1 was the first
        // that declares the platforms besides macOS: without them IDEKitCore is built for iOS 12 and does
        // not compile.
        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryMacOSDirectory.libraryPath("IDEKit"),
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/IDEKit",
                from: "0.1.2",
            ),
        ),

        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryMuiltplePlatfromDirectory.libraryPath("RxSwiftPlus"),
                isRelative: true,
            ),
            .package(
                path: "../../RxSwiftPlus",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/RxSwiftPlus",
                from: "0.2.5",
            ),
        ),

        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryMacOSDirectory.libraryPath("RxAppKit"),
                isRelative: true,
            ),
            .package(
                path: "../../RxAppKit",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/RxAppKit",
                // 0.6.0 is the first release whose outline adapters decide "nothing changed" by
                // `differenceIdentifier` and `isContentEqual` instead of `==`. Outline nodes keep
                // `==` on identity so that rows stay expanded across an update, so below 0.6.0 an
                // update that only changes a subtree is dropped. The workspaces resolve 0.6.0
                // already; this floor keeps the package tests on the adapter the app runs.
                from: "0.6.0",
            ),
        ),
        
        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryIOSDirectory.libraryPath("RxUIKit"),
                isRelative: true,
            ),
            .package(
                path: "../../RxUIKit",
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/RxUIKit",
                from: "0.1.2",
            ),
        ),

        // swift-helper-service and swift-injection-peer are declared in
        // RuntimeViewerCore only, so their version floors and local candidates
        // live in one manifest. RuntimeViewerHelperClient imports their client
        // modules through RuntimeViewerCommunication, which links all of them,
        // and the daemon's entry point, which needs the server side, is
        // RuntimeViewerCore's RuntimeViewerService.

        // Reached directly rather than through swift-helper-service, whose
        // products RuntimeViewerCore gates to AppKit platforms: on iOS there is
        // no helper daemon to go through, so the app links the injector itself.
        // 0.6.0 is the first release with iOS support.
        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryMacOSDirectory.libraryPath("MachInjector"),
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/MxIris-Reverse-Engineering/MachInjector",
                from: "0.6.0",
            ),
        ),

        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryMacOSDirectory.libraryPath("RunningApplicationKit"),
                isRelative: true,
            ),
            .package(
                path: "../../RunningApplicationKit",
                isRelative: true,
            ),
            // 0.7.0 is the first release with the supplied-item-source API the device
            // process picker needs: `RunningItemSource` / `AnyRunningItemSource`,
            // `Configuration.tabs`, `processItemSource:` and `RestrictedProcess`.
            remote: .package(
                url: "https://github.com/Mx-Iris/RunningApplicationKit",
                from: "0.7.0",
            ),
        ),

        // The welcome page and What's New (RuntimeViewerAppUI, macOS only). 0.3.0 is the first
        // release with `sizeToFitContent(maximumHeight:)`, which makes a page as tall as its content:
        // at the framework's sheet size the 3.0 What's New, six rows, scrolled. 0.2.1 was the first
        // release whose page keeps the feature rows' 40-point icons: with 0.2.0 a page left at the
        // default spacing gave every row a zero-size icon, and its symbol was drawn over the title.
        // 0.2.0 brought `OBTemplatePage`, the page as values that the container assembles, which
        // the pages are drawn from. 0.1.1 was the first whose container opens at the size of the
        // framework's own sheets (with 0.1.0 the page's window was 0 × 0), and 0.1.0, the first
        // release, already links the private OnBoardingKit framework weakly, so the app still
        // launches on a system without it.
        .package(
            local: .package(
                path: MxIrisStudioWorkspace.personalLibraryMacOSDirectory.libraryPath("swift-onboardingkit"),
                isRelative: true,
            ),
            remote: .package(
                url: "https://github.com/Mx-Iris/swift-onboardingkit",
                from: "0.3.0",
            ),
        ),

        // LookInsideServer, the in-app server the LookInside UI inspector connects to. No target
        // here depends on it: the macOS app, the iOS app and its jailbroken variant link the
        // `LookInsideServer` product themselves, so that their Release settings can leave it out
        // through EXCLUDED_SOURCE_FILE_NAMES — a dependency reached through one of this package's
        // products could not be excluded per configuration. The visionOS app does not link it: the
        // release has no visionOS build.
        // It is declared here rather than in the Xcode project because only a manifest can prefer
        // a local checkout and fall back to the release: the LookInside monorepo's override, which
        // builds the server from source under the release package's identity, whenever it exists
        // on this Mac, without USING_LOCAL_DEPENDENCIES. The monorepo is reached through the
        // `.worktrees/LookInside-MonoRepo` link beside this checkout, which points at a worktree of
        // the monorepo kept for RuntimeViewer, not at its main checkout, as the Local workspace
        // reaches MachOSwiftSection's `next` worktree: Xcode opens a local package in one workspace
        // at a time, by its real directory, and LookInside.xcworkspace opens the override and
        // LookInside-Server, which the override's manifest names relative to itself
        // (Documentations/Guides/LocalDependencies.md).
        // A lock file resolved with it drops the LookInside-Release pin. The Tuist workspace
        // declares the release itself (Tuist/Package.swift): there this package is not a root, and
        // SwiftPM does not resolve a dependency no target of a non-root package uses.
        .package(
            local: .package(
                path: "../../LookInside-MonoRepo/LocalOverrides/LookInside-Release",
                isRelative: true,
                isEnabled: true,
            ),
            remote: .package(
                url: "https://github.com/LookInsideApp/LookInside-Release",
                from: "1.0.1",
            ),
        ),

        .package(
            url: "https://github.com/SnapKit/SnapKit",
            from: "6.0.0",
        ),
        
        .package(
            url: "https://github.com/ReactiveX/RxSwift",
            from: "6.10.2",
        ),

        // `Differentiable`, which the view models' rows conform to on every platform. RxAppKit
        // re-exports it on macOS; RxUIKit does not depend on it, so the iOS family takes it here.
        .package(
            url: "https://github.com/ra1028/DifferenceKit",
            from: "1.3.0",
        ),
        
        // 0.4.0 is the first release with `nsuiImage`, which replaced the misspelled `nsuiImgae`.
        .package(
            url: "https://github.com/Mx-Iris/SFSymbols",
            from: "0.4.0",
        ),
        
        .package(
            url: "https://github.com/CombineCommunity/RxCombine",
            from: "2.0.1",
        ),
        
        .package(
            url: "https://github.com/gringoireDM/RxEnumKit",
            from: "2.0.0",
        ),
        
        .package(
            url: "https://github.com/TrGiLong/RxConcurrency",
            from: "0.1.1",
        ),
        
        .package(
            url: "https://github.com/gohanlon/swift-memberwise-init-macro",
            from: "0.6.0",
        ),
        
        .package(
            url: "https://github.com/pointfreeco/swift-dependencies",
            from: "1.17.1",
        ),
        
        .package(
            url: "https://github.com/MxIris-Library-Forks/LateResponders",
            from: "1.1.0",
        ),
        
        .package(
            url: "https://github.com/ukushu/Ifrit",
            from: "4.0.0",
        ),
        
        .package(
            url: "https://github.com/MxIris-Library-Forks/fuzzy-search",
            from: "0.1.0",
        ),
        
        .package(
            url: "https://github.com/sindresorhus/KeyboardShortcuts",
            from: "2.4.0",
        ),
        
        .package(
            url: "https://github.com/MxIris-Library-Forks/swift-navigation",
            from: "2.11.100",
        ),

    ],
    targets: [
        .target(
            name: "RuntimeViewerArchitectures",
            dependencies: [
                .product(name: "RxSwift", package: "RxSwift"),
                .product(name: "RxCocoa", package: "RxSwift"),
                .product(name: "RxSwiftPlus", package: "RxSwiftPlus"),
                .product(name: "RxSwiftPlusMacro", package: "RxSwiftPlus"),
                .product(name: "RxDefaultsPlus", package: "RxSwiftPlus"),
                .product(name: "RxAppKit", package: "RxAppKit", condition: .when(platforms: appkitPlatforms)),
                .product(name: "RxUIKit", package: "RxUIKit", condition: .when(platforms: uikitPlatforms)),
                .product(name: "RxCombine", package: "RxCombine"),
                .product(name: "RxEnumKit", package: "RxEnumKit"),
                .product(name: "RxConcurrency", package: "RxConcurrency"),
                .product(name: "DifferenceKit", package: "DifferenceKit"),
                .product(name: "SwiftCoordinator", package: "swift-coordinator"),
                .product(name: "RxCoordinator", package: "swift-coordinator"),
                .product(name: "AppKitCoordinator", package: "swift-coordinator", condition: .when(platforms: appkitPlatforms)),
                .product(name: "UIKitCoordinator", package: "swift-coordinator", condition: .when(platforms: uikitPlatforms)),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
                .product(name: "SwiftNavigation", package: "swift-navigation"),
            ],
            swiftSettings: sharedSwiftSettings,
        ),

        .target(
            name: "RuntimeViewerUI",
            dependencies: [
                .product(name: "UIFoundation", package: "UIFoundation"),
                .product(name: "UIFoundationToolbox", package: "UIFoundation"),
                .product(name: "SnapKit", package: "SnapKit"),
                .product(name: "SFSymbols", package: "SFSymbols"),
                .product(name: "IDEKit", package: "IDEKit", condition: .when(platforms: appkitPlatforms)),
                .product(name: "LateResponders", package: "LateResponders"),
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms)),
                .product(name: "RunningApplicationKit", package: "RunningApplicationKit", condition: .when(platforms: appkitPlatforms)),
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts", condition: .when(platforms: appkitPlatforms)),

            ],
            swiftSettings: sharedSwiftSettings,
        ),

        .target(
            name: "RuntimeViewerSettings",
            dependencies: [
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "UIFoundationSettings", package: "UIFoundation"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
            ],
        ),

        .target(
            name: "RuntimeViewerSettingsUI",
            dependencies: [
                "RuntimeViewerUI",
                "RuntimeViewerSettings",
                .target(name: "RuntimeViewerHelperClient", condition: .when(platforms: appkitPlatforms)),
                .target(name: "RuntimeViewerSimulatorInstaller", condition: .when(platforms: appkitPlatforms)),
                // The Indexing page lists the connected engines for the
                // Always Index rows' engine menus.
                "RuntimeViewerEngineManagement",
                // The Search page shows the cross-reference settings only in a
                // build that has cross references (`RuntimeCrossReferences.isAvailable`).
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
                .product(name: "UIFoundationSettings", package: "UIFoundation"),
                .product(name: "UIFoundationSettingsUI", package: "UIFoundation"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
            ],
            resources: [
                .process("Resources"),
            ],
        ),

        .target(
            name: "RuntimeViewerSimulatorInstaller",
            dependencies: [
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
            ],
        ),

        .target(
            name: "RuntimeViewerApplication",
            dependencies: [
                "RuntimeViewerAppCore",
                "RuntimeViewerAppUI",
            ],
        ),

        // The app's view models and application logic. Everything here can be
        // built and driven in a unit test; no UI component appears here, and no
        // UI library is a dependency: views, controls, cells, menus, popovers,
        // windows, their delegates and adapters belong to RuntimeViewerAppUI
        // (Sources/AGENTS.md).
        .target(
            name: "RuntimeViewerAppCore",
            dependencies: [
                "RuntimeViewerArchitectures",
                "RuntimeViewerSettings",
                .target(name: "RuntimeViewerHelperClient", condition: .when(platforms: appkitPlatforms)),
                "RuntimeViewerEngineManagement",
                .target(name: "RuntimeViewerCatalystExtensions", condition: .when(platforms: appkitPlatforms)),
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerInjection", package: "RuntimeViewerCore"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
                .product(name: "MemberwiseInit", package: "swift-memberwise-init-macro"),
                .product(name: "IfritStatic", package: "Ifrit"),
                .product(name: "FuzzySearch", package: "fuzzy-search"),
                .product(name: "MachOImageTree", package: "MachOImageTree"),
                // The models of the window shell, no view among them.
                .product(name: "IDEKitCore", package: "IDEKit"),
            ],
        ),

        // The UI glue split out of the application layer: the adapters that set
        // up AppKit and AppKitPlus controls, the jump bar's items, the presenter
        // that feeds the toolbar's activity view, the coordinator that opens the
        // app's own windows and the navigation controller's transitions, the
        // Find query field's content as a FindQueryTerm, the drawing of the
        // icons and colours RuntimeViewerAppCore describes as values, and the
        // live values of the services RuntimeViewerAppCore declares (the
        // pasteboard, the Finder, `appRouter`).
        .target(
            name: "RuntimeViewerAppUI",
            dependencies: [
                "RuntimeViewerAppCore",
                "RuntimeViewerUI",
                "RuntimeViewerArchitectures",
                "RuntimeViewerSettingsUI",
                "RuntimeViewerEngineManagement",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "UIFoundation", package: "UIFoundation"),
                .product(name: "IDEKit", package: "IDEKit", condition: .when(platforms: appkitPlatforms)),
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms)),
                // UIKitPlus is AppKitPlus built for UIKit, its types under the `UI` prefix: the object icons'
                // `UIIcon` on iOS and visionOS.
                .product(name: "UIKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: uikitPlusPlatforms)),
                .product(name: "OnBoardingKit", package: "swift-onboardingkit", condition: .when(platforms: appkitPlatforms)),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
                .product(name: "MachOImageTreeUI", package: "MachOImageTree"),
            ],
        ),

        .target(
            name: "RuntimeViewerServiceHelper",
        ),

        // Imports HelperCommunication, HelperClient, the three service
        // interfaces and the endpoint registry's interface without naming them:
        // they come with RuntimeViewerCommunication, whose package declares
        // swift-helper-service and swift-injection-peer.
        .target(
            name: "RuntimeViewerHelperClient",
            dependencies: [
                "RuntimeViewerServiceHelper",
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
            ],
        ),

        // The iOS counterpart of RuntimeViewerHelperClient. On macOS injection
        // is delegated to a privileged helper daemon because an app cannot take
        // another process's task port; on iOS an app that escaped its sandbox
        // can, so this does the work in process and there is no daemon layer at
        // all.
        //
        // Builds everywhere rather than iOS-only, so the enumerator's buffer
        // sizing and injectability rules are covered by tests on a Mac. The
        // part that needs MachInjector is `#if os(iOS)` inside.
        .target(
            name: "RuntimeViewerDeviceInjection",
            dependencies: [
                "RuntimeViewerProcessEnumerationSupport",
                "RuntimeViewerRunningBoardSupport",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerInjection", package: "RuntimeViewerCore"),
                .product(name: "MachInjector", package: "MachInjector", condition: .when(platforms: [.iOS])),
            ],
        ),

        // `libproc` declarations the iOS SDK withholds. See the header: iOS
        // ships no <libproc.h> and no <sys/proc_info.h>, while every routine is
        // exported from the public libSystem.B.tbd.
        .target(
            name: "RuntimeViewerProcessEnumerationSupport",
        ),

        // The RunningBoardServices surface that stops a process being
        // suspended. Unlike the target above there is nothing to link: the iOS
        // SDK ships no stub for this framework at all, so the header declares
        // protocols and the implementation goes through the Objective-C
        // runtime. See its header for why naming a class would break the link.
        .target(
            name: "RuntimeViewerRunningBoardSupport",
        ),
        .target(
            name: "RuntimeViewerCatalystExtensions",
            dependencies: [
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
            ],
        ),

        // Engine discovery, lifecycle, sharing and mirroring without any UI
        // framework: no AppKit, no RxSwift, no Settings. The app layers icons,
        // Rx bridging and user notifications on top; a headless process links
        // this target alone.
        .target(
            name: "RuntimeViewerEngineManagement",
            dependencies: [
                .target(name: "RuntimeViewerHelperClient", condition: .when(platforms: appkitPlatforms)),
                .target(name: "RuntimeViewerCatalystExtensions", condition: .when(platforms: appkitPlatforms)),
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerInjection", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerUtilities", package: "RuntimeViewerCore"),
                .product(name: "Dependencies", package: "swift-dependencies"),
                .product(name: "DependenciesMacros", package: "swift-dependencies"),
            ],
        ),

        .testTarget(
            name: "RuntimeViewerArchitecturesTests",
            dependencies: ["RuntimeViewerArchitectures"],
        ),

        .testTarget(
            name: "RuntimeViewerSettingsTests",
            dependencies: [
                "RuntimeViewerSettings",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "UIFoundationSettings", package: "UIFoundation"),
            ],
        ),

        .testTarget(
            name: "RuntimeViewerDeviceInjectionTests",
            dependencies: [
                "RuntimeViewerDeviceInjection",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerInjection", package: "RuntimeViewerCore"),
            ],
        ),

        .testTarget(
            name: "RuntimeViewerSimulatorInstallerTests",
            dependencies: [
                .target(name: "RuntimeViewerSimulatorInstaller", condition: .when(platforms: appkitPlatforms)),
            ],
        ),

        .testTarget(
            name: "RuntimeViewerHelperClientTests",
            dependencies: [
                .target(name: "RuntimeViewerHelperClient", condition: .when(platforms: appkitPlatforms)),
            ],
        ),

        .testTarget(
            name: "RuntimeViewerEngineManagementTests",
            dependencies: [
                "RuntimeViewerEngineManagement",
                .target(name: "RuntimeViewerHelperClient", condition: .when(platforms: appkitPlatforms)),
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerInjection", package: "RuntimeViewerCore"),
            ],
        ),

        // What the application layer's two test targets share: a private engine, the ViewModel
        // test environment, fixtures, waiting on Rx streams, a router that records. It reaches
        // RuntimeViewerAppCore through `package` declarations, never `@testable import`, so it builds
        // in any configuration; and it imports no UI library and not Testing (Tests/AGENTS.md).
        .target(
            name: "RuntimeViewerAppTestingSupport",
            dependencies: [
                "RuntimeViewerAppCore",
                "RuntimeViewerArchitectures",
                "RuntimeViewerSettings",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
            ],
            path: "Tests/RuntimeViewerAppTestingSupport",
        ),

        // RuntimeViewerAppCore's tests, with nothing of the UI layer linked: the ViewModels and the
        // application logic, and the check that keeps UI components out of RuntimeViewerAppCore.
        .testTarget(
            name: "RuntimeViewerAppCoreTests",
            dependencies: [
                "RuntimeViewerAppCore",
                "RuntimeViewerAppTestingSupport",
                "RuntimeViewerArchitectures",
                "RuntimeViewerSettings",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCrossReferences", package: "RuntimeViewerCore"),
            ],
        ),

        // The tests of the UI layer: RuntimeViewerAppUI's glue and RuntimeViewerUI's views, and what
        // RuntimeViewerAppCore rewrote from a UI library checked against that library.
        .testTarget(
            name: "RuntimeViewerAppUITests",
            dependencies: [
                "RuntimeViewerAppUI",
                "RuntimeViewerAppCore",
                "RuntimeViewerSettingsUI",
                "RuntimeViewerAppTestingSupport",
                "RuntimeViewerUI",
                "RuntimeViewerArchitectures",
                "RuntimeViewerSettings",
                .product(name: "RuntimeViewerCore", package: "RuntimeViewerCore"),
                .product(name: "RuntimeViewerCommunication", package: "RuntimeViewerCore"),
                .product(name: "AppKitPlus", package: "AppKitPlus-Release", condition: .when(platforms: appkitPlatforms)),
                .product(name: "OnBoardingKit", package: "swift-onboardingkit", condition: .when(platforms: appkitPlatforms)),
            ],
        ),

        // Tooling, not part of the app: runs UpdatePackagesScript.sh from Xcode — right-click
        // RuntimeViewerPackages in the Project navigator and choose UpdatePackages. It needs
        // Xcode's command-plugin sandbox switched off; see "From Xcode" in AGENTS.md.
        .plugin(
            name: "UpdatePackages",
            capability: .command(
                intent: .custom(
                    verb: "update-packages",
                    description: "Update the package pins of the RuntimeViewer workspaces to the newest versions their manifests allow."
                )
            )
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
