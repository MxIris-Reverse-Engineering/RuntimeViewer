import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// `SidebarRootCellViewModel.smartExpansionItems`: what a double-click on a collapsed row of the
/// image list expands (proposal `sidebar-smart-folder-expansion`).
@Suite("SidebarRootCellViewModel smart expansion")
@MainActor
struct SidebarRootSmartExpansionTests {
    private let root = SidebarRootCellViewModel(
        node: Fixtures.imageTree(
            rootName: "Dyld Shared Cache",
            imagePaths: [
                "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
                "/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",
                "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/AE.framework/Versions/A/AE",
                "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/LaunchServices",
                "/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit",
                "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent",
                "/System/Library/Frameworks/UIKit.framework/UIKit",
                "/Applications/Sample.app/Contents/MacOS/Sample",
                "/Applications/Sample.app/Contents/Frameworks/SampleKit.framework/Versions/A/SampleKit",
                "/Applications/Sample.app/Contents/PlugIns/Share.appex/Contents/MacOS/Share",
                "/Applications/Sample.app/Contents/XPCServices/Helper.xpc/Contents/MacOS/Helper",
                "/usr/lib/libobjc.A.dylib",
            ]
        )
    )

    @Test("a plain folder expands only itself")
    func plainFolderExpandsOnlyItself() throws {
        let frameworks = try cell(at: "/System/Library/Frameworks")

        #expect(paths(of: frameworks.smartExpansionItems) == ["/System/Library/Frameworks"])
    }

    @Test("a root group expands only itself")
    func rootGroupExpandsOnlyItself() {
        #expect(root.smartExpansionItems.map(\.node.name) == ["Dyld Shared Cache"])
    }

    @Test("a root named like a bundle, as a bundle opened from disk is, expands as a bundle")
    func bundleNamedRootExpandsAsABundle() {
        let openedApplication = SidebarRootCellViewModel(
            node: Fixtures.imageTree(
                rootName: "Sample.app",
                imagePaths: [
                    "/Contents/MacOS/Sample",
                    "/Contents/PlugIns/Share.appex/Contents/MacOS/Share",
                ]
            )
        )

        #expect(openedApplication.smartExpansionItems.map(\.node.name) == ["Sample.app", "Contents", "MacOS", "PlugIns"])
    }

    @Test("a versioned framework expands its folders down to its binary")
    func versionedFrameworkExpandsFoldersDownToItsBinary() throws {
        let appKit = try cell(at: "/System/Library/Frameworks/AppKit.framework")

        #expect(paths(of: appKit.smartExpansionItems) == [
            "/System/Library/Frameworks/AppKit.framework",
            "/System/Library/Frameworks/AppKit.framework/Versions",
            "/System/Library/Frameworks/AppKit.framework/Versions/C",
        ])
    }

    @Test("a framework expands the folders holding nested bundles but not the nested bundles")
    func frameworkExpandsNestedBundleFoldersButNotNestedBundles() throws {
        let coreServices = try cell(at: "/System/Library/Frameworks/CoreServices.framework")
        let webKit = try cell(at: "/System/Library/Frameworks/WebKit.framework")

        #expect(paths(of: coreServices.smartExpansionItems) == [
            "/System/Library/Frameworks/CoreServices.framework",
            "/System/Library/Frameworks/CoreServices.framework/Versions",
            "/System/Library/Frameworks/CoreServices.framework/Versions/A",
            "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks",
        ])
        #expect(paths(of: webKit.smartExpansionItems) == [
            "/System/Library/Frameworks/WebKit.framework",
            "/System/Library/Frameworks/WebKit.framework/Versions",
            "/System/Library/Frameworks/WebKit.framework/Versions/A",
            "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices",
        ])
    }

    @Test("a flat framework expands only itself, its binary being right inside")
    func flatFrameworkExpandsOnlyItself() throws {
        let uiKit = try cell(at: "/System/Library/Frameworks/UIKit.framework")

        #expect(paths(of: uiKit.smartExpansionItems) == ["/System/Library/Frameworks/UIKit.framework"])
    }

    @Test("an application expands Contents, MacOS, Frameworks, PlugIns and XPCServices")
    func applicationExpandsContentsMacOSFrameworksPlugInsAndXPCServices() throws {
        let application = try cell(at: "/Applications/Sample.app")

        #expect(paths(of: application.smartExpansionItems) == [
            "/Applications/Sample.app",
            "/Applications/Sample.app/Contents",
            "/Applications/Sample.app/Contents/Frameworks",
            "/Applications/Sample.app/Contents/MacOS",
            "/Applications/Sample.app/Contents/PlugIns",
            "/Applications/Sample.app/Contents/XPCServices",
        ])
    }

    @Test("a nested bundle, double-clicked in turn, expands down to its own binary")
    func nestedBundleExpandsDownToItsOwnBinary() throws {
        let webContent = try cell(at: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc")

        #expect(paths(of: webContent.smartExpansionItems) == [
            "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc",
            "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents",
            "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS",
        ])
    }

    @Test("every row comes after its parent")
    func parentsComeBeforeTheirChildren() throws {
        let application = try cell(at: "/Applications/Sample.app")
        let items = application.smartExpansionItems

        for (index, item) in items.enumerated().dropFirst() {
            let parentIndex = try #require(items.firstIndex { $0.node === item.node.parent })
            #expect(parentIndex < index)
        }
    }

    @Test("an image expands nothing")
    func leafExpandsNothing() throws {
        let libobjc = try cell(at: "/usr/lib/libobjc.A.dylib")

        #expect(libobjc.smartExpansionItems.isEmpty)
    }

    @Test("a folder whose children are all filtered out is not expanded")
    func folderWhoseChildrenAreAllFilteredOutIsNotExpanded() throws {
        let coreServices = try cell(at: "/System/Library/Frameworks/CoreServices.framework")
        let nestedFrameworks = try cell(at: "/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks")

        nestedFrameworks.applyFilterOutcome(filteredChildren: [])

        #expect(paths(of: coreServices.smartExpansionItems) == [
            "/System/Library/Frameworks/CoreServices.framework",
            "/System/Library/Frameworks/CoreServices.framework/Versions",
            "/System/Library/Frameworks/CoreServices.framework/Versions/A",
        ])
    }

    // MARK: - Helpers

    /// The row of the node at `path`, walked down from the root by name.
    private func cell(at path: String) throws -> SidebarRootCellViewModel {
        var current = root
        for name in path.split(separator: "/") {
            current = try #require(current.children.first { $0.node.name == name }, "no row named \(name) on the way to \(path)")
        }
        return current
    }

    private func paths(of items: [SidebarRootCellViewModel]) -> [String] {
        items.map(\.node.path)
    }
}
