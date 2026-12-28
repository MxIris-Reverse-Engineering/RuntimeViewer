#if os(macOS)

import AppKit
import Dependencies
import Testing
import RuntimeViewerCore
import RuntimeViewerUI
@testable import RuntimeViewerAppUI

/// A window whose engine went away keeps its source in the runtime source picker, marked
/// disconnected, and describes its icon by the engine's identifier: the provider answers with the
/// icon it last drew for that engine. The test value follows no engine manager, so every engine is
/// one the manager does not hold.
@Suite("Engine icons by identifier")
@MainActor
struct RuntimeEngineIconProviderTests {
    @Dependency(\.runtimeEngineIconProvider) private var runtimeEngineIconProvider

    @Test("an engine the manager no longer holds gets the icons last drawn for it")
    func iconProviderReturnsLastIconForDepartedEngine() {
        let engine = RuntimeEngine(source: .local, engineID: "RuntimeEngineIconProviderTests.departed")
        let listIcon = runtimeEngineIconProvider.icon(for: engine)
        let sourcePickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: engine)

        #expect(runtimeEngineIconProvider.icon(forEngineID: engine.engineID) === listIcon)
        #expect(runtimeEngineIconProvider.sourcePickerIcon(forEngineID: engine.engineID) == sourcePickerIcon)
    }

    @Test("an engine never drawn gets the generic executable icon")
    func neverDrawnEngineGetsGenericIcon() {
        let genericIcon = NSWorkspace.shared.icon(for: .unixExecutable)

        #expect(runtimeEngineIconProvider.icon(forEngineID: "RuntimeEngineIconProviderTests.neverDrawn").tiffRepresentation == genericIcon.tiffRepresentation)
        guard case .image(let image) = runtimeEngineIconProvider.sourcePickerIcon(forEngineID: "RuntimeEngineIconProviderTests.neverDrawn") else {
            Issue.record("a never-drawn engine's source picker icon is not the generic picture")
            return
        }
        #expect(image.tiffRepresentation == genericIcon.tiffRepresentation)
    }

    @Test("DriverKit cache draws the same local machine icon as My Mac")
    func driverKitCacheUsesMachineIcon() {
        let localEngine = RuntimeEngine(source: .local, engineID: "RuntimeEngineIconProviderTests.local")
        let driverKitEngine = RuntimeEngine(source: .driverKitCache, engineID: "RuntimeEngineIconProviderTests.driverkit")

        let localIcon = runtimeEngineIconProvider.icon(for: localEngine)
        let driverKitIcon = runtimeEngineIconProvider.icon(for: driverKitEngine)
        #expect(driverKitIcon.tiffRepresentation == localIcon.tiffRepresentation)

        let localPickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: localEngine)
        let driverKitPickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: driverKitEngine)
        switch (localPickerIcon, driverKitPickerIcon) {
        case (.symbol(let localImage), .symbol(let driverKitImage)),
             (.image(let localImage), .image(let driverKitImage)):
            #expect(driverKitImage.tiffRepresentation == localImage.tiffRepresentation)
        default:
            Issue.record("DriverKit source picker icon kind did not match My Mac's")
        }
    }

    @Test("Kernel cache draws the same local machine icon as My Mac")
    func kernelCacheUsesMachineIcon() {
        let localEngine = RuntimeEngine(source: .local, engineID: "RuntimeEngineIconProviderTests.local-kernel")
        let kernelEngine = RuntimeEngine(source: .kernelCache, engineID: "RuntimeEngineIconProviderTests.kernel")

        let localIcon = runtimeEngineIconProvider.icon(for: localEngine)
        let kernelIcon = runtimeEngineIconProvider.icon(for: kernelEngine)
        #expect(kernelIcon.tiffRepresentation == localIcon.tiffRepresentation)

        let localPickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: localEngine)
        let kernelPickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: kernelEngine)
        switch (localPickerIcon, kernelPickerIcon) {
        case (.symbol(let localImage), .symbol(let kernelImage)),
             (.image(let localImage), .image(let kernelImage)):
            #expect(kernelImage.tiffRepresentation == localImage.tiffRepresentation)
        default:
            Issue.record("Kernel source picker icon kind did not match My Mac's")
        }
    }

    @Test("ExclaveKit cache draws the same local machine icon as My Mac")
    func exclaveKitCacheUsesMachineIcon() {
        let localEngine = RuntimeEngine(source: .local, engineID: "RuntimeEngineIconProviderTests.local-exclavekit")
        let exclaveKitEngine = RuntimeEngine(source: .exclaveKitCache, engineID: "RuntimeEngineIconProviderTests.exclavekit")

        let localIcon = runtimeEngineIconProvider.icon(for: localEngine)
        let exclaveKitIcon = runtimeEngineIconProvider.icon(for: exclaveKitEngine)
        #expect(exclaveKitIcon.tiffRepresentation == localIcon.tiffRepresentation)

        let localPickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: localEngine)
        let exclaveKitPickerIcon = runtimeEngineIconProvider.sourcePickerIcon(for: exclaveKitEngine)
        switch (localPickerIcon, exclaveKitPickerIcon) {
        case (.symbol(let localImage), .symbol(let exclaveKitImage)),
             (.image(let localImage), .image(let exclaveKitImage)):
            #expect(exclaveKitImage.tiffRepresentation == localImage.tiffRepresentation)
        default:
            Issue.record("ExclaveKit source picker icon kind did not match My Mac's")
        }
    }
}

#endif
