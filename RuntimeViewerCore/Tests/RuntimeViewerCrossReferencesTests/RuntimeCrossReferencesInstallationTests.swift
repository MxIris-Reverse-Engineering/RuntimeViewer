import Testing
import Foundation
@testable import RuntimeViewerCore
@testable import RuntimeViewerCrossReferences

/// `RuntimeCrossReferences.install()` is the one call every process serving an
/// engine owes this module, and forgetting it is no compile error — only a
/// peer that looks to a host like a build too old to have these commands.
@Suite("RuntimeCrossReferences installation", .enabled(if: RuntimeCrossReferences.isAvailable, "a build without the analysis installs nothing"))
struct RuntimeCrossReferencesInstallationTests {
    @Test("install() puts every cross-reference command on a new connection, once")
    func installAddsEveryCrossReferenceCommand() {
        RuntimeCrossReferences.install()
        // Twice on purpose: the app and the XPC services it embeds each call
        // it, and the second must be a no-op rather than a second copy.
        RuntimeCrossReferences.install()

        let installedNames = InstalledCrossReferenceCommands.installedNames()
        let documentedNames = CrossReferenceWireFormatTests.documentedCommandNames.map { RuntimeEngine.CommandName.namespacePrefix + $0.shortName }

        #expect(Set(installedNames) == Set(documentedNames))
        #expect(Set(installedNames).count == installedNames.count)
    }
}
