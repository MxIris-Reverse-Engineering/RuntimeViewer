#if os(macOS)

import Foundation
import Testing
import RuntimeViewerCore
import RuntimeViewerAppTestingSupport
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI
@testable import RuntimeViewerSettingsUI

@Suite("Exclave AppUI and SettingsUI integration")
@MainActor
struct ExclaveAppUITests {
    @Test("FileSettingsView dependencyCachesFooterText follows all four (KernelCache, ExclaveKit) trait quadrants")
    func fileSettingsFooterFollowsTraitQuadrants() {
        let openSourceFooter = FileSettingsView.dependencyCachesFooterText(
            isKernelCacheAvailable: false,
            isExclaveKitAvailable: false
        )
        #expect(!openSourceFooter.localizedCaseInsensitiveContains("kernel"))
        #expect(!openSourceFooter.localizedCaseInsensitiveContains("exclave"))

        let kernelOnlyFooter = FileSettingsView.dependencyCachesFooterText(
            isKernelCacheAvailable: true,
            isExclaveKitAvailable: false
        )
        #expect(kernelOnlyFooter.localizedCaseInsensitiveContains("kernel"))
        #expect(!kernelOnlyFooter.localizedCaseInsensitiveContains("exclave"))

        let exclaveOnlyFooter = FileSettingsView.dependencyCachesFooterText(
            isKernelCacheAvailable: false,
            isExclaveKitAvailable: true
        )
        #expect(!exclaveOnlyFooter.localizedCaseInsensitiveContains("kernel"))
        #expect(exclaveOnlyFooter.localizedCaseInsensitiveContains("exclave"))

        let bothOfficialFooter = FileSettingsView.dependencyCachesFooterText(
            isKernelCacheAvailable: true,
            isExclaveKitAvailable: true
        )
        #expect(bothOfficialFooter.localizedCaseInsensitiveContains("kernel"))
        #expect(bothOfficialFooter.localizedCaseInsensitiveContains("exclave"))
    }

    @Test("EditorJumpBarItem.representedFileURL is nil for virtual ExclaveCore SYSTEM group even on case-insensitive macOS APFS")
    func jumpBarDoesNotResolveVirtualExclaveSystemGroupToHostSystemDirectory() {
        let localEngine = RuntimeEngine(source: .local, engineID: "ExclaveAppUITests.representedFileURL")
        let environment = ViewModelTestEnvironment(runtimeEngine: localEngine)
        let store = environment.make { EditorJumpBarItemStore(documentState: environment.documentState) }
        #expect(store.readsThisMacsDisk)

        let rootNode = RuntimeImageNode("exclavecore_bundle.t8150.RELEASE.im4p")
        let systemGroup = rootNode.child(named: "SYSTEM", explicitPath: "SYSTEM")
        let kernelLeaf = systemGroup.child(named: "kernel", explicitPath: "SYSTEM/kernel")

        let systemGroupItem = EditorJumpBarItem(
            content: .folder(systemGroup),
            name: systemGroup.name,
            icon: nil,
            parentItem: nil,
            store: store
        )
        #expect(systemGroupItem.representedFileURL == nil)

        // A relative path that happens to exist under cwd must still be rejected by leading-slash guard,
        // and compartment image items have no disk URL.
        let kernelImageItem = EditorJumpBarItem(
            content: .image(path: kernelLeaf.path, node: kernelLeaf),
            name: kernelLeaf.name,
            icon: nil,
            parentItem: systemGroupItem,
            store: store
        )
        #expect(kernelImageItem.representedFileURL == nil)

        let currentWorkingDirectoryRelativeItem = EditorJumpBarItem(
            content: .image(path: ".", node: nil),
            name: ".",
            icon: nil,
            parentItem: nil,
            store: store
        )
        #expect(currentWorkingDirectoryRelativeItem.representedFileURL == nil)
    }

    @Test("EditorJumpBarItemStore preserves SYSTEM before APP for ExclaveCore bundles")
    func jumpBarPreservesSystemBeforeAppOrder() {
        let environment = ViewModelTestEnvironment(runtimeEngine: nil)
        let store = environment.make { EditorJumpBarItemStore(documentState: environment.documentState) }

        let rootNode = RuntimeImageNode("exclavecore_bundle.t8150.RELEASE.im4p", preservesChildOrder: true)
        let systemGroup = rootNode.child(named: "SYSTEM", explicitPath: "SYSTEM")
        systemGroup.child(named: "kernel", explicitPath: "SYSTEM/kernel")
        let applicationGroup = rootNode.child(named: "APP", explicitPath: "APP")
        applicationGroup.child(named: "roottask", explicitPath: "APP/roottask")

        let rootItem = EditorJumpBarItem(
            content: .folder(rootNode),
            name: rootNode.name,
            icon: nil,
            parentItem: nil,
            store: store
        )
        let childNames = store.childItems(of: rootItem)?.map(\.pathComponentName)
        #expect(childNames == ["SYSTEM", "APP"])

        // Default nodes (preservesChildOrder == false) continue sorting alphabetically.
        let standardRootNode = RuntimeImageNode("standard-folder")
        standardRootNode.child(named: "SYSTEM")
        standardRootNode.child(named: "APP")
        let standardRootItem = EditorJumpBarItem(
            content: .folder(standardRootNode),
            name: standardRootNode.name,
            icon: nil,
            parentItem: nil,
            store: store
        )
        let standardChildNames = store.childItems(of: standardRootItem)?.map(\.pathComponentName)
        #expect(standardChildNames == ["APP", "SYSTEM"])
    }
}

#endif
