import RuntimeViewerArchitectures
import RuntimeViewerCore
import RuntimeViewerSettings
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// End-to-end behaviour of the content pane against a real engine. The
/// fetch/render split itself, fetch counting and failure recovery are pinned
/// with an injected provider in `ContentTextPipelineTests`.
@Suite("ContentTextViewModel")
@MainActor
struct ContentTextViewModelTests {
    private let router = MockRouter<ContentRoute>()
    private let runtimeObjectClickedRelay = PublishRelay<RuntimeObject>()
    private let runtimeObjectOpenedInNewTabRelay = PublishRelay<RuntimeObject>()

    @Test("renders the shown object's interface and names its image")
    func rendersInterface() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsString = try await engine.runtimeObject(named: "NSString", kind: .objc(.type(.class)), in: TestImages.foundation)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(for: nsString, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let rendered = try await nextValue(from: output.interface, timeout: 120)
        #expect(rendered.string.contains("@interface NSString"))
        #expect(try await nextValue(from: output.imageNameOfRuntimeObject) == "Foundation")
    }

    @Test("runtimeObjectName is the pane's own object, whatever the document selects")
    func runtimeObjectNameIsThePanesOwn() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let nsString = try await engine.runtimeObject(named: "NSString", kind: .objc(.type(.class)), in: TestImages.foundation)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(for: nsObject, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        // Nothing is selected, as in the iOS apps, whose sidebar opens objects through routes of
        // their own: the title is still the object's.
        #expect(try await nextValue(from: output.runtimeObjectName) == "NSObject")

        environment.documentState.selectionRouter.trigger(.open(nsString, in: .focusedTab))
        _ = try await nextValue(from: environment.documentState.$selectedRuntimeObject, timeout: 60) { $0?.name == "NSString" }

        #expect(try await nextValue(from: output.runtimeObjectName) == "NSObject")
    }

    @Test("clicking a type link resolves it through the engine and pushes it")
    func clickingLinkPushesResolvedObject() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, _) = makeViewModel(for: nsObject, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        runtimeObjectClickedRelay.accept(nsObject)

        let selected = try await nextValue(from: environment.documentState.$selectedRuntimeObject, timeout: 60) { $0 != nil }
        #expect(selected?.name == "NSObject")
        #expect(environment.documentState.editorArea.focusedPane.tabs.count == 1)
    }

    @Test("opening a type link in a new tab adds an active tab showing it")
    func openingLinkInNewTabAddsTab() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, _) = makeViewModel(for: nsObject, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        runtimeObjectOpenedInNewTabRelay.accept(nsObject)

        let editorArea = try await nextValue(from: environment.documentState.$editorArea, timeout: 60) { $0.focusedPane.tabs.count == 2 }
        #expect(editorArea.focusedPane.activeTabIndex == 1)
        #expect(editorArea.focusedPane.tabs[1].object?.name == "NSObject")
    }

    @Test("a type link the engine cannot resolve reports runtimeObjectNotFound instead of navigating")
    func unresolvableLinkReportsNotFound() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(for: nsObject, in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        async let notFound: Void = nextValue(from: output.runtimeObjectNotFound, timeout: 60)
        try await settleMainQueue()

        runtimeObjectClickedRelay.accept(
            Fixtures.runtimeObject(name: "RuntimeViewerApplicationTestsMissingClass", kind: .objc(.type(.class)))
        )

        try await notFound
        #expect(environment.documentState.selectedRuntimeObject == nil)
    }

    @Test("a content loading delay from Settings › Developer holds back even an interface that is already cached")
    func developerDelayHoldsBackCachedInterface() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        // Warms the document's interface cache, so what follows would come back at once
        // without the delay — which is what makes a slow result attributable to it.
        let (warmingViewModel, warmingOutput) = makeViewModel(for: nsObject, in: environment)
        _ = try await nextValue(from: warmingOutput.interface, timeout: 120)
        withExtendedLifetime(warmingViewModel) {}

        environment.settings.developer.isEnabled = true
        environment.settings.developer.contentLoadingDelay = 0.8
        let clock = ContinuousClock()
        let startInstant = clock.now
        let (delayedViewModel, delayedOutput) = makeViewModel(for: nsObject, in: environment)
        defer { withExtendedLifetime(delayedViewModel) {} }
        _ = try await nextValue(from: delayedOutput.interface, timeout: 60)

        #expect(clock.now - startInstant >= .milliseconds(800))
    }

    // MARK: - C records a C++ class claimed

    /// What opens a C struct as a C object — Open Quickly, a bookmark, a Find hit, the word cloud —
    /// shows its C page even when the image's C++ section claimed it, so the tab, the history and the
    /// page's links all read it as the C record they name; a link in the content pane opens the
    /// C++ class, as the sidebar lists it (proposal `cplusplus-records-from-objc-encodings`). The
    /// record is whichever the listing with C++ objects leaves out of the C list, so the test
    /// assumes no record's name; AppSupportUI is an image that has some.
    @Test("a claimed C struct opened as a C object shows its C page, and a link to it opens the C++ class")
    func claimedCStructShowsItsCPageAndItsLinkOpensTheCPlusPlusClass() async throws {
        let appSupportUIPath = "/System/Library/PrivateFrameworks/AppSupportUI.framework/Versions/A/AppSupportUI"
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "ContentTextViewModelTests.claimedRecord", loading: [appSupportUIPath])
        defer { Task { await engine.stop() } }
        let cStructs = try await engine.objects(in: appSupportUIPath).filter { $0.kind == .c(.struct) }
        let cStructNamesListedWithCPlusPlusObjects = Set(
            try await engine.objects(in: appSupportUIPath, includesCPlusPlusObjects: true)
                .filter { $0.kind == .c(.struct) }
                .map(\.name)
        )
        let cStruct = try #require(
            cStructs.sorted().first { !cStructNamesListedWithCPlusPlusObjects.contains($0.name) },
            "the listing with C++ objects claims none of AppSupportUI's C structs"
        )
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = makeViewModel(for: cStruct, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let rendered = try await nextValue(from: output.interface, timeout: 120)
        #expect(
            !rendered.string.contains("// Data members (from Objective-C type encodings)"),
            "\(cStruct.name), opened as a C struct, shows the C++ class's page: \(rendered.string.prefix(300))"
        )

        runtimeObjectClickedRelay.accept(cStruct)

        let selected = try await nextValue(from: environment.documentState.$selectedRuntimeObject, timeout: 60) { $0 != nil }
        #expect(selected?.kind == .cPlusPlus(.class), "a link to \(cStruct.name) opened \(String(describing: selected))")
    }

    // MARK: - Helpers

    private func makeViewModel(
        for runtimeObject: RuntimeObject,
        in environment: ViewModelTestEnvironment
    ) -> (ContentTextViewModel, ContentTextViewModel.Output) {
        let viewModel = environment.make {
            ContentTextViewModel(runtimeObject: runtimeObject, documentState: environment.documentState, router: router)
        }
        let output = viewModel.transform(
            .init(
                runtimeObjectClicked: runtimeObjectClickedRelay.asSignal(),
                runtimeObjectOpenedInNewTab: runtimeObjectOpenedInNewTabRelay.asSignal(),
                interfaceDisplayed: .empty()
            )
        )
        return (viewModel, output)
    }
}
