import RuntimeViewerArchitectures
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The two placeholder ViewModels add nothing to `ViewModel<Route>`, so they
/// double as the concrete subjects for the base class's own contract.
@Suite("ViewModel base class")
@MainActor
struct ViewModelBaseTests {
    private let environment = ViewModelTestEnvironment()
    private let contentRouter = MockRouter<ContentRoute>()
    private let inspectorRouter = MockRouter<InspectorRoute>()

    @Test("placeholder view models keep the document state and router they were created with")
    func placeholdersKeepCollaborators() {
        let (contentViewModel, inspectorViewModel) = environment.make {
            (
                ContentPlaceholderViewModel(documentState: environment.documentState, router: contentRouter),
                InspectorPlaceholderViewModel(documentState: environment.documentState, router: inspectorRouter)
            )
        }

        #expect(contentViewModel.documentState === environment.documentState)
        #expect(contentViewModel.router === contentRouter)
        #expect(inspectorViewModel.documentState === environment.documentState)
        #expect(inspectorViewModel.router === inspectorRouter)
    }

    @Test("mergedGenerationOptions is the image's effective options with the live transformer settings applied")
    func mergedOptionsCombineEffectiveOptionsAndTransformer() {
        let viewModel = makePlaceholder()
        let engine = environment.documentState.runtimeEngine
        let overriddenImagePath = "/usr/lib/libobjc.A.dylib"
        environment.settings.generationOptions.updateOverride(forImageAt: overriddenImagePath, in: engine) {
            $0.swiftInterfaceOptions.printFieldOffset = true
        }

        var expected = environment.settings.generationOptions.effectiveOptions(forImageAt: overriddenImagePath, in: engine)
        expected.transformer = environment.settings.transformer
        #expect(expected.swiftInterfaceOptions.printFieldOffset)
        #expect(viewModel.mergedGenerationOptions(forImageAt: overriddenImagePath) == expected)

        // Another image of the engine follows the global options.
        var expectedGlobal = environment.settings.generationOptions.global
        expectedGlobal.transformer = environment.settings.transformer
        #expect(viewModel.mergedGenerationOptions(forImageAt: "/usr/lib/libSystem.B.dylib") == expectedGlobal)
    }

    /// The iOS family's content pane printed with the default transformer whatever Settings ›
    /// Transformer said, until the merge stopped being macOS only (proposal `app-core-off-macos-gate`).
    /// One code path for every platform now; this pins that it reads the setting, changed from its
    /// default, and leaves the SourceEditor marks to the editor's switches.
    @Test("the request options take the transformer from the settings, changed or not")
    func requestOptionsTakeTheTransformerFromSettings() {
        environment.settings.transformer.objc.cType.isEnabled.toggle()
        let changedTransformer = environment.settings.transformer
        #expect(changedTransformer != Transformer.Configuration())

        let merged = environment.settings.mergingRequestOptions(into: environment.settings.generationOptions.global)
        #expect(merged.transformer == changedTransformer)
        #expect(merged.marksCommentStructure == environment.settings.editor.drawsCommentTags)
        #expect(merged.marksAttachedMacros == environment.settings.editor.showsMacroExpansionsInline)
        #expect(merged.marksCImportedTypeNames == environment.settings.editor.showsCImportedTypeNameTags)
    }

    @Test("commonLoading is false until tracked work starts and false again once it ends")
    func commonLoadingFollowsTrackedActivity() async throws {
        let viewModel = makePlaceholder()
        #expect(try await nextValue(from: viewModel.commonLoading) == false)

        let inFlightWork = Observable<Never>.never().trackActivity(viewModel._commonLoading).subscribe()
        #expect(try await nextValue(from: viewModel.commonLoading, where: { $0 }) == true)

        inFlightWork.dispose()
        #expect(try await nextValue(from: viewModel.commonLoading, where: { !$0 }) == false)
    }

    @Test("delayedLoading never reports work that finishes within its 100 ms grace period")
    func delayedLoadingIgnoresShortWork() async throws {
        let viewModel = makePlaceholder()
        async let observed = values(from: viewModel.delayedLoading, during: 0.5)
        try await settleMainQueue()

        let inFlightWork = Observable<Never>.never().trackActivity(viewModel._commonLoading).subscribe()
        try await Task.sleep(for: .milliseconds(30))
        inFlightWork.dispose()

        #expect(try await observed.contains(true) == false)
    }

    /// Measures the wait rather than watching a quiet window: a window has to end before the
    /// grace period does, which at 100 ms leaves too little slack to be reliable.
    @Test("delayedLoading reports work that outlives its 100 ms grace period, and not before")
    func delayedLoadingReportsLongWork() async throws {
        let viewModel = makePlaceholder()
        let clock = ContinuousClock()
        let workStartInstant = clock.now
        let inFlightWork = Observable<Never>.never().trackActivity(viewModel._commonLoading).subscribe()
        defer { inFlightWork.dispose() }

        #expect(try await nextValue(from: viewModel.delayedLoading, where: { $0 }) == true)
        #expect(clock.now - workStartInstant >= .milliseconds(100))
    }

    private func makePlaceholder() -> ContentPlaceholderViewModel {
        environment.make {
            ContentPlaceholderViewModel(documentState: environment.documentState, router: contentRouter)
        }
    }
}
