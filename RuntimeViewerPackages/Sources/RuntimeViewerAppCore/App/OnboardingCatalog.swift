#if os(macOS)

import Foundation
import RuntimeViewerCore
import RuntimeViewerCrossReferences

/// Every onboarding page the app has: the welcome page, and What's New by feature release.
///
/// **A feature release's version bump comes with its What's New.** `OnboardingCatalogTests` reads
/// `MARKETING_VERSION` from `Configurations/Version.xcconfig` and fails while the catalog has no page for
/// its feature release. The pages are written by hand from the release's changelogs (`Changelogs/`),
/// whose entries are whole sentences: a row here is a short title, one sentence and a symbol.
///
/// A build without cross references (`RuntimeCrossReferences.isAvailable`) leaves out what speaks of
/// them: the welcome page's Find row says Find alone, and What's New has no Cross References row in 3.0
/// and no Functions and Disassembly row in 3.1. One without kernelcache support
/// (`RuntimeKernelCache.isAvailable`) has no row on the kernel.
public struct OnboardingCatalog: Sendable {
    public var welcomePage: OnboardingPage
    /// What's New, by feature release. A release without an entry shows none.
    public var whatsNewPages: [FeatureRelease: OnboardingPage]

    public init(welcomePage: OnboardingPage, whatsNewPages: [FeatureRelease: OnboardingPage]) {
        self.welcomePage = welcomePage
        self.whatsNewPages = whatsNewPages
    }

    /// The page Help › What's New in RuntimeViewer shows: the release's own, or else the latest one
    /// before it. `nil` when there is none up to the release.
    public func latestWhatsNewPage(upTo release: FeatureRelease) -> OnboardingPage? {
        whatsNewPages
            .filter { $0.key <= release }
            .max { $0.key < $1.key }?
            .value
    }
}

extension OnboardingCatalog {
    /// RuntimeViewer's pages.
    public static let runtimeViewer = OnboardingCatalog(
        welcomePage: OnboardingPage(
            kind: .welcome,
            title: "Welcome to RuntimeViewer",
            bodyText: "Read the Objective-C, Swift and C++ interfaces of the images on your Mac, in other processes and on your devices.",
            image: .appIcon,
            features: [
                .init("Every Interface", description: "Browse the Objective-C, Swift and C++ objects of any image, printed with Xcode’s syntax highlighting.", symbol: .squareStack3dUp),
                .init("Jump Through Types", description: "Click a type in an interface to open it, and go back the way you came.", symbol: .arrowRightCircle),
                .init("Beyond This Process", description: "Attach to a running app, a Mac Catalyst app, the Simulator or a device, or open files from disk.", symbol: .appConnectedToAppBelowFill),
                welcomeFindFeature,
                .init("Made for Agents", description: "An MCP server and runtime-viewer-cli give coding agents the same interfaces.", symbol: .terminal),
            ]
        ),
        whatsNewPages: [
            FeatureRelease(major: 3, minor: 0): OnboardingPage(
                kind: .whatsNew(FeatureRelease(major: 3, minor: 0)),
                title: "What’s New in RuntimeViewer 3.0",
                features: [
                    .init("Find Navigator", description: "Search the interfaces of every indexed image, find types with their hierarchy, and find members.", symbol: .magnifyingglass),
                ] + crossReferenceFeatures + [
                    .init("Files from Disk", description: "Open Mach-O files, bundles, folders and dyld shared caches, each in its own window.", symbol: .folder),
                    .init("C++ Interfaces", description: "Classes and namespaces recovered from RTTI, vtables and symbols, printed and exported as headers.", symbol: .curlybraces),
                    .init("Editor Panes", description: "Split the content area; each pane has its own tabs, history and jump bar.", symbol: .rectangleSplit2x1),
                    .init("Command-Line Tool", description: "runtime-viewer-cli ships inside the app and works without it running.", symbol: .terminal),
                ]
            ),
            FeatureRelease(major: 3, minor: 1): OnboardingPage(
                kind: .whatsNew(FeatureRelease(major: 3, minor: 1)),
                title: "What’s New in RuntimeViewer 3.1",
                features: kernelFeatures + [
                    .init("DriverKit", description: "My Mac (DriverKit) lists the frameworks of this Mac’s DriverKit shared cache.", symbol: .shippingbox),
                ] + disassemblyFeatures + [
                    .init("Filter Scope for Every Image", description: "Choose in Settings what object lists show, and override it for a single image.", symbol: .sliderHorizontal3),
                    .init("Lighter Indexing", description: "Dependencies stay searchable without keeping their indexes in memory.", symbol: .memorychip),
                    .init("More Swift Options", description: "Generation Options adds export status, module selectors, private source files and more.", symbol: .swift),
                ]
            ),
        ]
    )

    /// The welcome page's row on Find, which names cross references only in a build that has them.
    private static let welcomeFindFeature: OnboardingPage.Feature = RuntimeCrossReferences.isAvailable
        ? OnboardingPage.Feature("Find and Cross References", description: "Search every indexed interface and follow callers, callees and type references.", symbol: .magnifyingglass)
        : OnboardingPage.Feature("Find Across Images", description: "Search every indexed interface for text and members, and find types with their hierarchy.", symbol: .magnifyingglass)

    /// What's New 3.0's Cross References row, in a build that has them.
    private static let crossReferenceFeatures: [OnboardingPage.Feature] = RuntimeCrossReferences.isAvailable
        ? [OnboardingPage.Feature("Cross References", description: "See who calls a method, what it calls and which functions use a type.", symbol: .arrowTriangleBranch)]
        : []

    /// What's New 3.1's row on the kernel, in a build that reads kernelcaches.
    private static let kernelFeatures: [OnboardingPage.Feature] = RuntimeKernelCache.isAvailable
        ? [OnboardingPage.Feature("The Kernel", description: "My Mac (Kernel) lists this Mac’s kernel and its extensions, with IOKit’s C++ classes.", symbol: .cpu)]
        : []

    /// What's New 3.1's Functions and Disassembly row, in a build that has the commands.
    private static let disassemblyFeatures: [OnboardingPage.Feature] = RuntimeCrossReferences.isAvailable
        ? [OnboardingPage.Feature("Functions and Disassembly", description: "runtime-viewer-cli and MCP clients list an image’s functions and disassemble them.", symbol: .terminal)]
        : []
}

#endif
