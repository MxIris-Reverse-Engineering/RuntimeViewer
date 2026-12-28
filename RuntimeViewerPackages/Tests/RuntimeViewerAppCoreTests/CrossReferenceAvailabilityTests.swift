import Foundation
import Testing
@testable import RuntimeViewerCore
@testable import RuntimeViewerCrossReferences
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// A build without the cross-reference analysis — one from the public sources, where
/// `RuntimeCrossReferences.isAvailable` is false — shows no entry to it: no cross-reference mode in
/// the Find navigator, no Find Type References on an object, no References tab in the Inspector, no
/// preparation and no Cross References row in the Report, no onboarding row about it. An official
/// build keeps every one (proposal `cross-references-official-builds-only`).
///
/// Each test asserts the branch of the configuration it is built in, so the package's tests run
/// once without and once with `--traits SwiftDisassembler` cover both.
@Suite("Cross references only in official builds", .serialized)
@MainActor
struct CrossReferenceAvailabilityTests {
    private nonisolated static let imagePath = "/Scripted/libCrossReferenceAvailability.dylib"

    private static let crossReferenceModes: [FindMode] = [.callHierarchy, .callees, .typeReferences]

    private static let nsObject = Fixtures.runtimeObject(name: "NSObject", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)

    private static let descriptionMethod = RuntimeMemberReference(object: nsObject, name: "description", kind: .objcMethod, isStatic: false)

    @Test("the Find navigator leaves out the cross-reference modes, and the recent queries in them, without cross references")
    func findModesLeaveOutCrossReferenceModesWhenUnavailable() {
        let isAvailable = RuntimeCrossReferences.isAvailable
        let expectedModes = isAvailable ? FindMode.allCases : FindMode.allCases.filter { !Self.crossReferenceModes.contains($0) }

        #expect(FindMode.availableCases == expectedModes)
        let modeComponent = FindModePathComponent.path(for: FindQuery())[1]
        #expect(modeComponent.menuChoices == expectedModes.map(FindModePathChoice.mode))

        // The recent queries are shared through the defaults with an official build, which
        // records Call Hierarchy queries too.
        let callHierarchyQuery = FindQuery(mode: .callHierarchy, text: "-[NSObject description]")
        let textQuery = FindQuery(text: "NSObject")
        let offeredQueries: [FindQuery] = isAvailable ? [callHierarchyQuery, textQuery] : [textQuery]
        #expect(FindRecentQueries.offered([callHierarchyQuery, textQuery]) == offeredQueries)
    }

    @Test("an object offers no Find Type References, a member no Find Call Hierarchy or Find Callees, without cross references")
    func objectMenusLeaveOutFindTypeReferencesWhenUnavailable() {
        let isAvailable = RuntimeCrossReferences.isAvailable

        #expect(RuntimeObjectAction.actions(for: Self.nsObject).contains(.findTypeReferences) == isAvailable)
        // The content pane's menus, the main menu's commands and the Find result rows' menus.
        let typeModes: [FindMode] = isAvailable ? [.typeReferences] : []
        let memberModes: [FindMode] = isAvailable ? [.callHierarchy, .callees] : []
        #expect(FindCrossReferenceRequest.requests(for: Self.nsObject).map(\.mode) == typeModes)
        #expect(FindCrossReferenceRequest.requests(for: Self.descriptionMethod).map(\.mode) == memberModes)
        #expect(FindResultNode.object(Self.nsObject, children: []).crossReferenceModes == typeModes)

        let environment = ViewModelTestEnvironment()
        environment.documentState.selectionRouter.trigger(.open(Self.nsObject, in: .focusedTab))
        #expect((environment.documentState.crossReferenceRequest(.typeReferences) != nil) == isAvailable, "the main menu's Find Type References")
    }

    #if canImport(Network)
    @Test("Keep Cross References Ready asks the engine to prepare nothing without cross references")
    func preparationNeverDispatchesWhenUnavailable() async throws {
        let peer = try await ScriptedPeer.make(label: "CrossReferenceAvailabilityTests.preparation")
        defer { Task { await peer.stop() } }
        let preparedImagePaths = RecordedPreparedImagePaths()
        peer.serve(.interfaceCorpusCoverage) { RuntimeInterfaceCorpusCoverage.empty }
        peer.serve(.indexedImagePaths) { [Self.imagePath] }
        peer.serve(.crossReferenceSetPreparedByteLimit) { RuntimeEngineEmpty() }
        peer.serve(.crossReferencePreparedByteCount) { 0 }
        peer.serve(.crossReferencePrepare, reading: PreparationEnvelope.self) { envelope in
            await preparedImagePaths.record(envelope.request.imagePath)
            return RuntimeCrossReferencePreparationOutcome.prepared(RuntimeCrossReferencePreparation(referenceCount: 1, byteCount: 10))
        }
        let environment = ViewModelTestEnvironment(runtimeEngine: peer.client)
        environment.settings.indexing.isEnabled = false
        environment.settings.search.isCorpusEnabled = false
        environment.settings.search.isCrossReferencePreparationEnabled = true
        let coordinator = environment.make { CrossReferencePreparationCoordinator(engine: peer.client) }
        defer { withExtendedLifetime(coordinator) {} }

        coordinator.requestPreparation(of: Self.imagePath)

        if RuntimeCrossReferences.isAvailable {
            try await waitUntil(timeout: 10) { coordinator.preparationStatesByImagePath[Self.imagePath]?.isPrepared == true }
            #expect(await preparedImagePaths.imagePaths.contains(Self.imagePath))
        } else {
            #expect(coordinator.preparationStatesByImagePath.isEmpty, "nothing is waiting")
            // The engine's indexed images are asked for as the coordinator starts, too.
            try await Task.sleep(for: .milliseconds(500))
            #expect(coordinator.preparationStatesByImagePath.isEmpty)
            #expect(coordinator.finishedPreparations.isEmpty, "no preparation failed either")
            #expect(await preparedImagePaths.imagePaths.isEmpty)
        }
    }
    #endif

    @Test("the Report has no Cross References row without cross references, even with images and memory to show")
    func reportTreeHasNoCrossReferencesRowWhenUnavailable() {
        let category = ReportTreeBuilder().crossReferenceCategory(
            states: [Self.imagePath: .pending],
            followedImagePaths: [],
            finishedPreparations: [],
            isUnsupportedByEngine: false,
            isEnabled: true,
            keptByteCount: 1_000_000
        )

        #expect((category?.identifier == .category(.crossReferences)) == RuntimeCrossReferences.isAvailable)
    }

    @Test("the Inspector shows no References tab without cross references; a protocol has none in any build")
    func inspectorHasNoReferencesTabWhenUnavailable() {
        let nsCopying = Fixtures.runtimeObject(name: "NSCopying", kind: .objc(.type(.protocol)), imagePath: TestImages.libobjc)

        #expect(InspectorReferencesViewModel.showsTab(for: Self.nsObject) == RuntimeCrossReferences.isAvailable)
        #expect(!InspectorReferencesViewModel.showsTab(for: nsCopying))
    }

    #if os(macOS)
    @Test("no onboarding page mentions cross references without them")
    func onboardingLeavesOutCrossReferencesWhenUnavailable() {
        let catalog = OnboardingCatalog.runtimeViewer
        let features = ([catalog.welcomePage] + Array(catalog.whatsNewPages.values)).flatMap(\.features)
        let mentionsCrossReferences = features.contains { feature in
            feature.title.localizedCaseInsensitiveContains("cross reference")
                || feature.description.localizedCaseInsensitiveContains("cross reference")
                || feature.description.localizedCaseInsensitiveContains("callers")
        }

        #expect(mentionsCrossReferences == RuntimeCrossReferences.isAvailable)
    }
    #endif

    @Test("an official build keeps every entry to cross references", .enabled(if: RuntimeCrossReferences.isAvailable))
    func officialBuildsKeepEveryEntry() {
        #expect(Set(Self.crossReferenceModes).isSubset(of: Set(FindMode.availableCases)))
        #expect(RuntimeObjectAction.actions(for: Self.nsObject).contains(.findTypeReferences))
        #expect(!FindCrossReferenceRequest.requests(for: Self.descriptionMethod).isEmpty)
        #expect(InspectorReferencesViewModel.showsTab(for: Self.nsObject))
        let category = ReportTreeBuilder().crossReferenceCategory(
            states: [Self.imagePath: .pending],
            followedImagePaths: [],
            finishedPreparations: [],
            isUnsupportedByEngine: false,
            isEnabled: true
        )
        #expect(category != nil)
    }

    /// The parts of a preparation request the test reads, in the progress envelope it travels in.
    private struct PreparationEnvelope: Codable {
        struct Request: Codable {
            let imagePath: String
        }

        let request: Request
    }
}

private actor RecordedPreparedImagePaths {
    private(set) var imagePaths: [String] = []

    func record(_ imagePath: String) {
        imagePaths.append(imagePath)
    }
}
