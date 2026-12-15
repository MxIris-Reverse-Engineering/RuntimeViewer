#if os(macOS)

import Testing
import RuntimeViewerCrossReferences
@testable import RuntimeViewerSettingsUI

/// Settings › Indexing's Heuristic Discovery footer says what a dependency
/// whose index was let go is still found by. Cross references are among them
/// only in a build that has cross references: a build from the public sources
/// names nothing it does not have (proposal
/// `cross-references-official-builds-only`).
///
/// Each test asserts the branch of the configuration it is built in, so the
/// package's tests run once without and once with `--traits SwiftDisassembler`
/// cover both.
@Suite("Indexing settings footer by build")
struct IndexingSettingsFooterTests {
    private static let footer = IndexingSettingsView.heuristicDiscoveryFooter

    @Test("A build without cross references leaves them out of the Heuristic Discovery footer", .enabled(if: !RuntimeCrossReferences.isAvailable))
    func footerLeavesOutCrossReferencesWhenUnavailable() {
        #expect(!Self.footer.localizedCaseInsensitiveContains("cross reference"), "\(Self.footer)")
        #expect(Self.footer.contains("Open Quickly's object search and relationship searches cover them only once you open them"), "\(Self.footer)")
    }

    @Test("An official build names cross references among what reaches a dependency only once it is opened", .enabled(if: RuntimeCrossReferences.isAvailable))
    func footerNamesCrossReferencesInOfficialBuilds() {
        #expect(Self.footer.contains("Open Quickly's object search, relationship searches and cross references cover them only once you open them"), "\(Self.footer)")
    }
}

#endif
