import RuntimeViewerArchitectures
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The base class produces no objects of its own (`buildRuntimeObjects` is
/// empty), which makes it the right subject for the load-state machine and
/// the pure `makeSections` helper. Real object lists are covered by
/// `SidebarRuntimeObjectListViewModelTests`.
@Suite("SidebarRuntimeObjectViewModel")
@MainActor
struct SidebarRuntimeObjectViewModelTests {
    private let router = MockRouter<SidebarRuntimeObjectRoute>()
    private let loadImageRelay = PublishRelay<Void>()

    // MARK: - makeSections

    @Test("makeSections groups by kind, orders sections by kind and keeps encounter order inside a section")
    func makeSectionsGroupsAndOrders() {
        let environment = ViewModelTestEnvironment()
        let cells = environment.make {
            [
                Fixtures.runtimeObject(name: "SwiftA", kind: .swift(.type(.class))),
                Fixtures.runtimeObject(name: "ObjCX", kind: .objc(.type(.class))),
                Fixtures.runtimeObject(name: "SwiftB", kind: .swift(.type(.class))),
                Fixtures.runtimeObject(name: "ObjCP", kind: .objc(.type(.protocol))),
            ]
            .map { SidebarRuntimeObjectCellViewModel(runtimeObject: $0) }
        }

        let sections = SidebarRuntimeObjectViewModel.makeSections(from: cells)

        #expect(sections.map(\.kind) == [.objc(.type(.class)), .objc(.type(.protocol)), .swift(.type(.class))])
        #expect(sections.map { $0.objects.map(\.runtimeObject.name) } == [["ObjCX"], ["ObjCP"], ["SwiftA", "SwiftB"]])
        #expect(sections.map(\.title) == ["Objective-C Class", "Objective-C Protocol", "Swift Class"])
    }

    @Test("makeSections of nothing is nothing")
    func makeSectionsOfNothing() {
        #expect(SidebarRuntimeObjectViewModel.makeSections(from: []).isEmpty)
    }

    // MARK: - Load state

    @Test("an image the engine has loaded that yields no objects reports loaded and empty")
    func loadedImageWithoutObjects() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = try makeViewModel(imagePath: TestImages.libobjc, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.loadState) { $0 == .loaded } == .loaded)
        #expect(try await nextValue(from: output.isEmpty) == true)
        #expect(try await nextValue(from: output.emptyText) == "libobjc.A.dylib is loaded however does not appear to contain any classes or protocols")
    }

    @Test("an image the process has not loaded reports notLoaded until the user asks to load it")
    func unloadedImageLoadsOnRequest() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "RuntimeViewerApplicationTests.unloaded-image")
        let candidate = try await unloadedImage(in: engine)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let (viewModel, output) = try makeViewModel(imageNode: candidate, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        #expect(try await nextValue(from: output.loadState) { $0 == .notLoaded } == .notLoaded)
        #expect(try await nextValue(from: output.notLoadedText) == "\(candidate.name) is not yet loaded")

        loadImageRelay.accept(())

        #expect(try await nextValue(from: output.loadState, timeout: 60) { $0 == .loaded } == .loaded)
        #expect(try await engine.isImageLoaded(path: candidate.path))
    }

    @Test("an engine that cannot answer surfaces a load error with the image path")
    func unreachableEngineSurfacesError() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: TestRuntimeEngine.makeUnreachable())
        let (viewModel, output) = try makeViewModel(imagePath: TestImages.libobjc, in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        let failedState = try await nextValue(from: output.loadState) { state in
            if case .loadError = state { return true }
            return false
        }
        guard case .loadError(let error) = failedState else {
            Issue.record("expected loadError, got \(failedState)")
            return
        }
        let errorText = try await nextValue(from: output.errorText)
        #expect(errorText.contains(TestImages.libobjc))
        // A failure from another process is never a `DyldOpenError` here — the
        // app's "My Mac" forwards to the local XPC service, so dyld's message
        // arrives as the description of a transport error — and the text has
        // to carry what that error says.
        #expect(errorText.contains(error.localizedDescription), "the text does not say what went wrong: \(errorText)")
    }

    // MARK: - Counterpart

    @Test("a counterpart request pushes the other face of the row's class")
    func counterpartRequestPushesTheOtherFace() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let bridgedClass = try await bridgedClassWithSwiftFace(in: engine)
        let expectedCounterpart = try #require(try await engine.counterpart(for: bridgedClass))
        let counterpartRequestedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let (viewModel, _) = try makeViewModel(imagePath: TestImages.foundation, counterpartRequested: counterpartRequestedRelay.asSignal(), in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        counterpartRequestedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: bridgedClass) })

        let selected = try await nextValue(from: environment.documentState.$selectedRuntimeObject) { $0 == expectedCounterpart }
        #expect(selected?.kind == .swift(.type(.class)))
        #expect(router.triggeredRoutes.isEmpty)
    }

    /// The marks promise a face the image may not find: here a row marked as a
    /// bridged class that the image does not have at all.
    @Test("a counterpart the image cannot find is reported and nothing is pushed")
    func missingCounterpartIsReported() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let unmatchableClass = Fixtures.runtimeObject(name: "NoSuchBridgedClass", kind: .objc(.type(.class)), imagePath: TestImages.foundation, properties: [.isSwiftClass])
        let counterpartRequestedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let (viewModel, _) = try makeViewModel(imagePath: TestImages.foundation, counterpartRequested: counterpartRequestedRelay.asSignal(), in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let disposeBag = DisposeBag()
        let reportedErrors = ReplaySubject<any Error>.create(bufferSize: 1)
        viewModel.errorRelay.bind(to: reportedErrors).disposed(by: disposeBag)

        counterpartRequestedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: unmatchableClass) })

        let reportedError = try await nextValue(from: reportedErrors)
        let notFound = try #require(reportedError as? SidebarRuntimeObjectViewModel.CounterpartNotFoundError)
        #expect(notFound.runtimeObject == unmatchableClass)
        #expect(environment.documentState.selectedRuntimeObject == nil)
    }

    // MARK: - Tags

    @Test("a click on a row's Private tag opens the private declaration popover for that row")
    func privateTagClickOpensPopoverForRow() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: try await TestRuntimeEngine.shared())
        let tagClickedRelay = PublishRelay<SidebarRuntimeObjectViewModel.TagClick>()
        let (viewModel, _) = try makeViewModel(imagePath: TestImages.libobjc, tagClicked: tagClickedRelay.asSignal(), in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let privateType = Fixtures.runtimeObject(
            name: "SwiftUI.EnabledKey",
            privateDeclarations: [RuntimePrivateDeclaration(name: "EnabledKey", discriminator: "_09CE35833F3876FE3A3A46977D61FC64")]
        )
        let cellViewModel = environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: privateType) }

        tagClickedRelay.accept(SidebarRuntimeObjectViewModel.TagClick(cellViewModel: cellViewModel, tagIdentifier: .privateDeclaration))

        let routes = try await triggeredRoutes { !$0.isEmpty }
        guard routes.count == 1, case .privateDeclaration(let routedCellViewModel) = routes[0] else {
            Issue.record("expected one privateDeclaration route, got \(routes)")
            return
        }
        #expect(routedCellViewModel === cellViewModel)
    }

    // MARK: - Scope

    /// The route carries no view: the coordinator finds the button to anchor
    /// at. What it does carry is the image whose scope the popover edits, the
    /// view model's own relay of whether a reveal suspended it, which the
    /// popover ends, and what the image has to offer.
    @Test("a press on the scope button opens the scope popover of the page's image")
    func scopeButtonOpensPopoverOfTheImage() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: try await TestRuntimeEngine.shared())
        let filterScopeClickedRelay = PublishRelay<Void>()
        let (viewModel, _) = try makeViewModel(imagePath: TestImages.libobjc, filterScopeClicked: filterScopeClickedRelay.asSignal(), in: environment)
        defer { withExtendedLifetime(viewModel) {} }

        filterScopeClickedRelay.accept(())

        let routes = try await triggeredRoutes { !$0.isEmpty }
        guard routes.count == 1, case .scope(let imagePath, let isSuspended, let availableKinds, let availableProperties) = routes[0] else {
            Issue.record("expected one scope route, got \(routes)")
            return
        }
        #expect(imagePath == TestImages.libobjc)
        #expect(isSuspended === viewModel.$isScopeSuspended)
        #expect(availableKinds == viewModel.availableKinds)
        #expect(availableProperties == viewModel.availableProperties)
    }

    // MARK: - Clicks

    @Test("a click on a row opens its object as a step of the focused tab's history, on every platform")
    func clickOpensInFocusedTabOnEveryPlatform() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: try await TestRuntimeEngine.shared())
        let runtimeObjectClickedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let (viewModel, _) = try makeViewModel(imagePath: TestImages.libobjc, runtimeObjectClicked: runtimeObjectClickedRelay.asSignal(), in: environment)
        defer { withExtendedLifetime(viewModel) {} }
        let first = Fixtures.runtimeObject(name: "First", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let second = Fixtures.runtimeObject(name: "Second", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)

        runtimeObjectClickedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: first) })
        runtimeObjectClickedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: second) })

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTab.object == second }
        #expect(editorArea.focusedPane.tabs.count == 1)
        #expect(editorArea.focusedPane.activeTab.history.entries.map(\.object) == [first, second])
        #expect(router.triggeredRoutes.isEmpty)
    }

    @Test("a click while the list and the content share one column makes the object the tab's only step")
    func collapsedColumnClickResetsTheTab() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: try await TestRuntimeEngine.shared())
        let runtimeObjectClickedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let runtimeObjectClickedInCollapsedColumnRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let (viewModel, _) = try makeViewModel(
            imagePath: TestImages.libobjc,
            runtimeObjectClicked: runtimeObjectClickedRelay.asSignal(),
            runtimeObjectClickedInCollapsedColumn: runtimeObjectClickedInCollapsedColumnRelay.asSignal(),
            in: environment
        )
        defer { withExtendedLifetime(viewModel) {} }
        let first = Fixtures.runtimeObject(name: "First", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let second = Fixtures.runtimeObject(name: "Second", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let third = Fixtures.runtimeObject(name: "Third", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        // Two steps first, so the tab has a history to lose.
        runtimeObjectClickedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: first) })
        runtimeObjectClickedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: second) })
        _ = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTab.history.entries.count == 2 }

        runtimeObjectClickedInCollapsedColumnRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: third) })

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTab.object == third }
        #expect(editorArea.focusedPane.tabs.count == 1)
        #expect(editorArea.focusedPane.activeTab.history.entries.map(\.object) == [third])
        #expect(router.triggeredRoutes.isEmpty)
    }

    @Test("Open Generated Interface while the list and the content share one column starts the tab at the header, so Back leads back to the list")
    func collapsedColumnGeneratedInterfaceStartsTheTabAtTheHeader() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: try await TestRuntimeEngine.shared())
        let runtimeObjectClickedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let runtimeObjectActionRequestedInCollapsedColumnRelay = PublishRelay<RuntimeObjectActionRequest>()
        let (viewModel, _) = try makeViewModel(
            imagePath: TestImages.libobjc,
            runtimeObjectClicked: runtimeObjectClickedRelay.asSignal(),
            runtimeObjectActionRequestedInCollapsedColumn: runtimeObjectActionRequestedInCollapsedColumnRelay.asSignal(),
            in: environment
        )
        defer { withExtendedLifetime(viewModel) {} }
        let first = Fixtures.runtimeObject(name: "First", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let second = Fixtures.runtimeObject(name: "Second", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        // One step first, so the tab has a history the request must not continue.
        runtimeObjectClickedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: first) })
        _ = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTab.object == first }

        runtimeObjectActionRequestedInCollapsedColumnRelay.accept(RuntimeObjectActionRequest(action: .openGeneratedInterface, runtimeObject: second))

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) {
            $0.focusedPane.activeTab.history.currentEntry == NavigationEntry(object: second, interfaceLanguage: .swift)
        }
        let history = editorArea.focusedPane.activeTab.history
        #expect(editorArea.focusedPane.tabs.count == 1)
        #expect(history.entries == [NavigationEntry(object: second), NavigationEntry(object: second, interfaceLanguage: .swift)])
        #expect(history.currentIndex == 1)
        #expect(router.triggeredRoutes.isEmpty)
    }

    @Test("every other command chosen while the list and the content share one column does what it does beside the content")
    func collapsedColumnOtherCommandsActAsUsual() async throws {
        let environment = ViewModelTestEnvironment(runtimeEngine: try await TestRuntimeEngine.shared())
        let runtimeObjectClickedRelay = PublishRelay<SidebarRuntimeObjectCellViewModel>()
        let runtimeObjectActionRequestedInCollapsedColumnRelay = PublishRelay<RuntimeObjectActionRequest>()
        let (viewModel, _) = try makeViewModel(
            imagePath: TestImages.libobjc,
            runtimeObjectClicked: runtimeObjectClickedRelay.asSignal(),
            runtimeObjectActionRequestedInCollapsedColumn: runtimeObjectActionRequestedInCollapsedColumnRelay.asSignal(),
            in: environment
        )
        defer { withExtendedLifetime(viewModel) {} }
        let first = Fixtures.runtimeObject(name: "First", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let second = Fixtures.runtimeObject(name: "Second", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        runtimeObjectClickedRelay.accept(environment.make { SidebarRuntimeObjectCellViewModel(runtimeObject: first) })
        _ = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.activeTab.object == first }

        runtimeObjectActionRequestedInCollapsedColumnRelay.accept(RuntimeObjectActionRequest(action: .openInNewTab, runtimeObject: second))

        let editorArea = try await nextValue(from: environment.documentState.$editorArea) { $0.focusedPane.tabs.count == 2 }
        #expect(editorArea.focusedPane.tabs.map { $0.history.entries.map(\.object) } == [[first], [second]])
        #expect(editorArea.focusedPane.activeTab.object == second)
    }

    // MARK: - Helpers

    /// The router's routes once `condition` holds; the view model triggers
    /// them from a main-actor task, after the event that caused them.
    private func triggeredRoutes(
        timeout: Duration = .seconds(5),
        where condition: ([SidebarRuntimeObjectRoute]) -> Bool
    ) async throws -> [SidebarRuntimeObjectRoute] {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(router.triggeredRoutes), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        return router.triggeredRoutes
    }

    /// A class of Foundation that is a Swift class bridged out and does find
    /// its Swift face — whichever the running system has first.
    private func bridgedClassWithSwiftFace(in engine: RuntimeEngine) async throws -> RuntimeObject {
        for object in try await engine.objects(in: TestImages.foundation) where object.counterpartKind == .swiftClass && object.name.hasPrefix("_Tt") {
            if try await engine.counterpart(for: object) != nil {
                return object
            }
        }
        throw MissingRuntimeObject(name: "a bridged Swift class with a Swift face", imagePath: TestImages.foundation)
    }

    private func makeViewModel(
        imagePath: String,
        runtimeObjectClicked: Signal<SidebarRuntimeObjectCellViewModel> = .empty(),
        runtimeObjectClickedInCollapsedColumn: Signal<SidebarRuntimeObjectCellViewModel> = .empty(),
        runtimeObjectActionRequestedInCollapsedColumn: Signal<RuntimeObjectActionRequest> = .empty(),
        counterpartRequested: Signal<SidebarRuntimeObjectCellViewModel> = .empty(),
        tagClicked: Signal<SidebarRuntimeObjectViewModel.TagClick> = .empty(),
        filterScopeClicked: Signal<Void> = .empty(),
        in environment: ViewModelTestEnvironment
    ) throws -> (SidebarRuntimeObjectViewModel, SidebarRuntimeObjectViewModel.Output) {
        let tree = Fixtures.imageTree(rootName: "Root", imagePaths: [imagePath])
        let leaf = try #require(tree.leaf(forImagePath: imagePath))
        return try makeViewModel(
            imageNode: leaf,
            runtimeObjectClicked: runtimeObjectClicked,
            runtimeObjectClickedInCollapsedColumn: runtimeObjectClickedInCollapsedColumn,
            runtimeObjectActionRequestedInCollapsedColumn: runtimeObjectActionRequestedInCollapsedColumn,
            counterpartRequested: counterpartRequested, tagClicked: tagClicked, filterScopeClicked: filterScopeClicked, in: environment)
    }

    private func makeViewModel(
        imageNode: RuntimeImageNode,
        runtimeObjectClicked: Signal<SidebarRuntimeObjectCellViewModel> = .empty(),
        runtimeObjectClickedInCollapsedColumn: Signal<SidebarRuntimeObjectCellViewModel> = .empty(),
        runtimeObjectActionRequestedInCollapsedColumn: Signal<RuntimeObjectActionRequest> = .empty(),
        counterpartRequested: Signal<SidebarRuntimeObjectCellViewModel> = .empty(),
        tagClicked: Signal<SidebarRuntimeObjectViewModel.TagClick> = .empty(),
        filterScopeClicked: Signal<Void> = .empty(),
        in environment: ViewModelTestEnvironment
    ) throws -> (SidebarRuntimeObjectViewModel, SidebarRuntimeObjectViewModel.Output) {
        let viewModel = environment.make {
            SidebarRuntimeObjectViewModel(imageNode: imageNode, documentState: environment.documentState, router: router)
        }
        let output = viewModel.transform(
            .init(
                runtimeObjectClicked: runtimeObjectClicked,
                runtimeObjectClickedInCollapsedColumn: runtimeObjectClickedInCollapsedColumn,
                runtimeObjectOpenedInNewTab: .empty(),
                loadImageClicked: loadImageRelay.asSignal(),
                filter: .just(.empty),
                isSearchCaseSensitive: .just(false),
                runtimeObjectCounterpartRequested: counterpartRequested,
                runtimeObjectActionRequestedInCollapsedColumn: runtimeObjectActionRequestedInCollapsedColumn,
                runtimeObjectTagClicked: tagClicked,
                filterScopeClicked: filterScopeClicked
            )
        )
        return (viewModel, output)
    }

    /// A shared-cache framework this process has not mapped yet. Loading it
    /// is process-wide, so only this suite may use these candidates.
    private func unloadedImage(in engine: RuntimeEngine) async throws -> RuntimeImageNode {
        let candidateNames = ["CoreMIDI", "ExternalAccessory", "Collaboration", "GameController", "MediaAccessibility"]
        for candidateName in candidateNames {
            guard let leaf = engine.imageNodes.lazy.compactMap({ $0.leaf(named: candidateName) }).first else { continue }
            if try await engine.isImageLoaded(path: leaf.path) == false {
                return leaf
            }
        }
        throw NoUnloadedCandidateImage(candidateNames: candidateNames)
    }
}

private struct NoUnloadedCandidateImage: Error, CustomStringConvertible {
    let candidateNames: [String]

    var description: String { "every candidate image is already loaded in this process: \(candidateNames)" }
}
