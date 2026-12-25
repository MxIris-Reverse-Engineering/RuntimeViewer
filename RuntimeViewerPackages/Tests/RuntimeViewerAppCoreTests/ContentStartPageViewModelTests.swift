#if os(macOS)

import Foundation
import Testing
@testable import RuntimeViewerCore
import RuntimeViewerArchitectures
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport
import RuntimeViewerSettings
import Semantic

/// The start page an empty editor pane shows (proposal `editor-start-page`), driven through
/// `ContentPlaceholderViewModel`: the engine's recent images while the sidebar is at its image list,
/// and the recent objects of the image the sidebar is in; on an image page (proposal
/// `image-page-start-page`), the recent objects of its image.
@Suite("Start page", .serialized)
@MainActor
struct ContentStartPageViewModelTests {
    /// A start page under test. The view model holds its router `unowned`, so the page keeps both.
    private struct StartPage {
        let router: MockRouter<ContentRoute>
        let viewModel: ContentPlaceholderViewModel
        let output: ContentPlaceholderViewModel.Output
        let showAllClicks: PublishRelay<Void>
        let recentItemOpenings: PublishRelay<ContentStartPageItemOpening>
        let pageAppearances: PublishRelay<Void>
    }

    /// What a provider throws: the image's objects, or an interface, could not be read.
    private struct ProviderFailure: Swift.Error {}

    /// An image whose objects cannot be read, so that the page lists every recent object as it is
    /// recorded: the fixtures' image is never loaded.
    private nonisolated static let unreadableImageObjects: ContentPlaceholderViewModel.ImageObjectsProvider = { _, _ in
        throw ProviderFailure()
    }

    /// An image that holds `objects`.
    private static func imageObjects(_ objects: [RuntimeObject]) -> ContentPlaceholderViewModel.ImageObjectsProvider {
        { _, _ in .objects(objects) }
    }

    /// An engine that has an interface for every object, so that every recent object opens.
    private nonisolated static let interfaceForEveryObject: ContentTextViewModel.InterfaceProvider = { object, _, _ in
        RuntimeObjectInterface(object: object, interfaceString: SemanticString(stringLiteral: "class \(object.name) {}"))
    }

    /// Makes the page. `nil` for a provider makes the page use its live one: the engine's objects,
    /// the document's interface cache.
    private func makeStartPage(
        in environment: ViewModelTestEnvironment,
        editorPaneIdentifier: EditorPaneIdentifier? = nil,
        recentItemsSource: ContentPlaceholderViewModel.RecentItemsSource = .sidebar,
        imageObjectsProvider: ContentPlaceholderViewModel.ImageObjectsProvider? = unreadableImageObjects,
        interfaceProvider: ContentTextViewModel.InterfaceProvider? = interfaceForEveryObject
    ) -> StartPage {
        let router = MockRouter<ContentRoute>()
        let viewModel = environment.make {
            ContentPlaceholderViewModel(
                documentState: environment.documentState,
                router: router,
                editorPaneIdentifier: editorPaneIdentifier,
                recentItemsSource: recentItemsSource,
                imageObjectsProvider: imageObjectsProvider,
                interfaceProvider: interfaceProvider
            )
        }
        let showAllClicks = PublishRelay<Void>()
        let recentItemOpenings = PublishRelay<ContentStartPageItemOpening>()
        let pageAppearances = PublishRelay<Void>()
        let output = viewModel.transform(.init(
            pageWillAppear: pageAppearances.asSignal(),
            showAllClicked: showAllClicks.asSignal(),
            recentItemOpened: recentItemOpenings.asSignal()
        ))
        return StartPage(router: router, viewModel: viewModel, output: output, showAllClicks: showAllClicks, recentItemOpenings: recentItemOpenings, pageAppearances: pageAppearances)
    }

    private func recentObjects(count: Int) -> [RuntimeObject] {
        (0 ..< count).map { Fixtures.runtimeObject(name: "Recent\($0)") }
    }

    private func engineKey(of environment: ViewModelTestEnvironment) -> String {
        Settings.Indexing.EngineReference.key(for: environment.documentState.runtimeEngine)
    }

    /// Records `objects` as the recent objects of the sample image, the only recent image, on the
    /// engine of `environment`.
    private func recordRecentObjects(_ objects: [RuntimeObject], in environment: ViewModelTestEnvironment) {
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: objects)],
        ]
    }

    private let otherImagePath = "/usr/lib/libOther.dylib"

    private let imageTree = Fixtures.imageTree(rootName: "Others", imagePaths: [Fixtures.sampleImagePath, "/usr/lib/libOther.dylib"])

    /// Takes the sidebar of `environment` into the image at `imagePath`, its object list loaded: the
    /// recent objects wait for that list until then (`DocumentState.sidebarImageListLoad`).
    private func enterImage(at imagePath: String = Fixtures.sampleImagePath, in environment: ViewModelTestEnvironment) throws {
        environment.documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: imagePath))))
        environment.documentState.makeSidebarImageListLoadReporter(forImageAt: imagePath).report(.settled)
    }

    // MARK: - Levels

    @Test("with the sidebar at its image list the page lists the engine's recent images under Recent Images")
    func sidebarAtTheImageListListsRecentImages() async throws {
        let environment = ViewModelTestEnvironment()
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: otherImagePath),
                RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "NotListed")]),
            ],
        ]
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.item) == [.image(path: otherImagePath), .image(path: Fixtures.sampleImagePath)])
        #expect(recentItems.first?.appearance.title == "libOther.dylib")
        #expect(ContentPlaceholderViewModel.recentImagesTitle == "Recent Images")
        // The title starts as Recent Images: only one that went to Recent Objects and back shows
        // that it follows the sidebar.
        try enterImage(in: environment)
        _ = try await nextValue(from: startPage.output.recentItemsTitle) { $0 == ContentPlaceholderViewModel.recentObjectsTitle }
        environment.documentState.selectionRouter.trigger(.switchImage(nil))
        _ = try await nextValue(from: startPage.output.recentItemsTitle) { $0 == ContentPlaceholderViewModel.recentImagesTitle }
    }

    @Test("with the sidebar in an image the page lists only that image's recent objects under Recent Objects")
    func sidebarInAnImageListsItsRecentObjects() async throws {
        let environment = ViewModelTestEnvironment()
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: otherImagePath, objects: [Fixtures.runtimeObject(name: "InOther", imagePath: otherImagePath)]),
                RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "InSample")]),
            ],
        ]
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["InSample"])
        #expect(try await nextValue(from: startPage.output.recentItemsTitle) == "Recent Objects")
        #expect(ContentPlaceholderViewModel.recentObjectsTitle == "Recent Objects")
    }

    @Test("the sidebar going into another image, or back to the image list, changes the list")
    func sidebarMovingChangesTheList() async throws {
        let environment = ViewModelTestEnvironment()
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: otherImagePath, objects: [Fixtures.runtimeObject(name: "InOther", imagePath: otherImagePath)]),
                RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "InSample")]),
            ],
        ]
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.first?.appearance.title == "InSample" }

        try enterImage(at: otherImagePath, in: environment)
        let otherImageItems = try await nextValue(from: startPage.output.recentItems) { $0.first?.appearance.title == "InOther" }
        environment.documentState.selectionRouter.trigger(.switchImage(nil))
        let imageItems = try await nextValue(from: startPage.output.recentItems) { $0.first?.item == .image(path: self.otherImagePath) }

        #expect(otherImageItems.map(\.appearance.title) == ["InOther"])
        #expect(imageItems.count == 2)
        #expect(startPage.viewModel.recentItemsTitle == "Recent Images")
    }

    @Test("the sidebar moving to another level turns Show All off")
    func sidebarMovingTurnsShowAllOff() async throws {
        let environment = ViewModelTestEnvironment()
        let imagePaths = [Fixtures.sampleImagePath] + (0 ..< 9).map { "/usr/lib/libImage\($0).dylib" }
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): imagePaths.map { RecentRuntimeImage(imagePath: $0, objects: []) },
        ]
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 8 }
        startPage.showAllClicks.accept(())
        #expect(startPage.viewModel.showAllButton == .showLess)

        try enterImage(in: environment)
        environment.documentState.selectionRouter.trigger(.switchImage(nil))

        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 8 }
        #expect(startPage.viewModel.showAllButton == .showAll)
    }

    @Test("the sidebar going from one image to another turns Show All off")
    func sidebarGoingToAnotherImageTurnsShowAllOff() async throws {
        let environment = ViewModelTestEnvironment()
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: otherImagePath, objects: (0 ..< 10).map { Fixtures.runtimeObject(name: "Other\($0)", imagePath: otherImagePath) }),
                RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: recentObjects(count: 10)),
            ],
        ]
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 8 }
        startPage.showAllClicks.accept(())
        #expect(startPage.viewModel.showAllButton == .showLess)

        try enterImage(at: otherImagePath, in: environment)

        let otherImageItems = try await nextValue(from: startPage.output.recentItems) { $0.first?.appearance.title == "Other0" }
        #expect(otherImageItems.count == 8)
        #expect(startPage.viewModel.showAllButton == .showAll)
    }

    @Test("on an iOS Simulator engine the image the sidebar is in lists the objects filed under its root's path")
    func simulatorImageListsItsObjects() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.simulator")
        engine.setDyldRootPathForTesting("/sim_root")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let rootedSamplePath = "/sim_root" + Fixtures.sampleImagePath
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: rootedSamplePath, objects: [Fixtures.runtimeObject(name: "Filed", imagePath: rootedSamplePath)]),
            ],
        ]
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Filed"])
    }

    @Test("an image the sidebar went into before the engine learned its root lists its objects from the next record")
    func listCatchesUpWithTheEnginesSpellingAtTheNextRecord() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.lateRoot")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let rootedSamplePath = "/sim_root" + Fixtures.sampleImagePath
        let filedImages = [RecentRuntimeImage(imagePath: rootedSamplePath, objects: [Fixtures.runtimeObject(name: "Filed", imagePath: rootedSamplePath)])]
        environment.appDefaults.recentRuntimeImagesByEngine = [engineKey(of: environment): filedImages]
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItemsTitle) { $0 == ContentPlaceholderViewModel.recentObjectsTitle }
        #expect(startPage.viewModel.recentItems.isEmpty)

        engine.setDyldRootPathForTesting("/sim_root")
        environment.appDefaults.recentRuntimeImagesByEngine = [engineKey(of: environment): filedImages + [RecentRuntimeImage(imagePath: otherImagePath)]]

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }
        #expect(recentItems.map(\.appearance.title) == ["Filed"])
    }

    // MARK: - Image Pages

    /// The recent objects of the sample image and of the other image, on the engine of
    /// `environment`; `sampleObjects` are the sample image's, most recent first.
    private func recordRecentObjectsOfBothImages(sampleObjects: [String] = ["InSample"], in environment: ViewModelTestEnvironment) {
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: otherImagePath, objects: [Fixtures.runtimeObject(name: "InOther", imagePath: otherImagePath)]),
                RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: sampleObjects.map { Fixtures.runtimeObject(name: $0) }),
            ],
        ]
    }

    @Test("an image page's start page lists that image's recent objects under Recent Objects with the sidebar at its image list")
    func imagePageListsItsImagesRecentObjects() async throws {
        let environment = ViewModelTestEnvironment()
        recordRecentObjectsOfBothImages(in: environment)
        let startPage = makeStartPage(in: environment, recentItemsSource: .objects(ofImageAt: Fixtures.sampleImagePath))
        defer { withExtendedLifetime(startPage) {} }
        #expect(startPage.viewModel.recentItemsTitle == ContentPlaceholderViewModel.recentObjectsTitle)

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["InSample"])
        #expect(startPage.viewModel.recentItemsTitle == ContentPlaceholderViewModel.recentObjectsTitle)
    }

    @Test("an image page's start page keeps listing its own image when the sidebar goes into another image")
    func imagePageIgnoresTheSidebar() async throws {
        let environment = ViewModelTestEnvironment()
        recordRecentObjectsOfBothImages(in: environment)
        let startPage = makeStartPage(in: environment, recentItemsSource: .objects(ofImageAt: Fixtures.sampleImagePath))
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.first?.appearance.title == "InSample" }

        try enterImage(at: otherImagePath, in: environment)
        // A record after the move: a page that followed the sidebar would list the other image now.
        recordRecentObjectsOfBothImages(sampleObjects: ["InSampleNew", "InSample"], in: environment)

        let recentItems = try await nextValue(from: startPage.output.recentItems) { $0.first?.appearance.title == "InSampleNew" }
        #expect(recentItems.map(\.appearance.title) == ["InSampleNew", "InSample"])
        #expect(startPage.viewModel.recentItemsTitle == ContentPlaceholderViewModel.recentObjectsTitle)
    }

    @Test("an image page's start page lists its objects without waiting for the sidebar's object list")
    func imagePageDoesNotWaitForTheSidebarsList() async throws {
        let environment = ViewModelTestEnvironment()
        recordRecentObjectsOfBothImages(in: environment)
        // The sidebar goes into the same image, its object list still loading: an empty tab's page
        // would wait for it.
        environment.documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: Fixtures.sampleImagePath))))
        let startPage = makeStartPage(in: environment, recentItemsSource: .objects(ofImageAt: Fixtures.sampleImagePath))
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["InSample"])
        #expect(startPage.viewModel.placeholder == .noSelection)
    }

    @Test("an image page's start page finds objects filed under the image's canonical spelling")
    func imagePageListsObjectsFiledUnderTheCanonicalSpelling() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.imagePageSimulator")
        engine.setDyldRootPathForTesting("/sim_root")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let rootedSamplePath = "/sim_root" + Fixtures.sampleImagePath
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [
                RecentRuntimeImage(imagePath: rootedSamplePath, objects: [Fixtures.runtimeObject(name: "Filed", imagePath: rootedSamplePath)]),
            ],
        ]
        let startPage = makeStartPage(in: environment, recentItemsSource: .objects(ofImageAt: Fixtures.sampleImagePath))
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Filed"])
    }

    @Test("opening a recent image the engine does not list shows its image page alone")
    func openingAnUnlistedRecentImageShowsItsPageAlone() async throws {
        let environment = ViewModelTestEnvironment()
        environment.appDefaults.recentRuntimeImagesByEngine = [engineKey(of: environment): [RecentRuntimeImage(imagePath: otherImagePath)]]
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))

        #expect(environment.documentState.editorArea.focusedPane.activeTab.imagePath == otherImagePath)
        #expect(environment.documentState.currentImageNode == nil)
    }

    @Test("opening a recent image the engine lists takes the sidebar into it as well")
    func openingAListedRecentImageTakesTheSidebarIntoIt() async throws {
        let engine = try await TestRuntimeEngine.makeConnectedWithItsFirstReloadOver(engineID: "ContentStartPageViewModelTests.openListedImage")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        _ = try #require(engine.imageNodes.lazy.compactMap { $0.leaf(forImagePath: TestImages.libobjc) }.first)
        environment.appDefaults.recentRuntimeImagesByEngine = [engineKey(of: environment): [RecentRuntimeImage(imagePath: TestImages.libobjc)]]
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))

        #expect(environment.documentState.editorArea.focusedPane.activeTab.imagePath == TestImages.libobjc)
        #expect(environment.documentState.currentImageNode?.path == TestImages.libobjc)
    }

    @Test("a recent image filed in the engine's canonical spelling takes the sidebar to the row the engine lists it under")
    func recentImageInCanonicalSpellingFindsItsRow() async throws {
        let engine = try await TestRuntimeEngine.makeConnectedWithItsFirstReloadOver(engineID: "ContentStartPageViewModelTests.openCanonicalImage")
        engine.setDyldRootPathForTesting("/sim_root")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let canonicalImagePath = "/sim_root" + TestImages.libobjc
        environment.appDefaults.recentRuntimeImagesByEngine = [engineKey(of: environment): [RecentRuntimeImage(imagePath: canonicalImagePath)]]
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))

        #expect(environment.documentState.currentImageNode?.path == TestImages.libobjc)
    }

    // MARK: - Objects of an image

    @Test("the start page lists the image's recent objects, most recent first")
    func listsTheEnginesRecentObjects() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects([Fixtures.runtimeObject(name: "Second"), Fixtures.runtimeObject(name: "First")], in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        let output = startPage.output

        let recentItems = try await nextValue(from: output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Second", "First"])
        #expect(recentItems.first?.appearance.pathComponents == [environment.documentState.runtimeEngine.source.description, "Sample"])
    }

    @Test("an object recorded by another window on the engine shows up")
    func objectRecordedElsewhereShowsUp() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        let output = startPage.output

        recordRecentObjects([Fixtures.runtimeObject(name: "Recorded")], in: environment)

        let recentItems = try await nextValue(from: output.recentItems) { !$0.isEmpty }
        #expect(recentItems.map(\.appearance.title) == ["Recorded"])
    }

    @Test("another engine's recent objects are not listed")
    func anotherEnginesRecentObjectsAreNotListed() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        environment.appDefaults.recentRuntimeImagesByEngine = [
            "scope:another-engine": [RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "Elsewhere")])],
            engineKey(of: environment): [RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "Here")])],
        ]
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }
        #expect(recentItems.map(\.appearance.title) == ["Here"])
    }

    @Test("a record on another engine leaves the list as it is")
    func recordOnAnotherEngineLeavesTheList() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects([Fixtures.runtimeObject(name: "Here")], in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        let listed = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        environment.appDefaults.recentRuntimeImagesByEngine["scope:another-engine"] = [RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "Elsewhere")])]
        environment.appDefaults.recentRuntimeImagesByEngine[engineKey(of: environment)] = [
            RecentRuntimeImage(imagePath: Fixtures.sampleImagePath, objects: [Fixtures.runtimeObject(name: "Next"), Fixtures.runtimeObject(name: "Here")]),
        ]

        let relisted = try await nextValue(from: startPage.output.recentItems) { $0.first?.appearance.title == "Next" }
        #expect(relisted.map(\.appearance.title) == ["Next", "Here"])
        #expect(listed.map(\.appearance.title) == ["Here"])
    }

    @Test("a window moved to another engine from inside an image lists that engine's recent images")
    func windowMovedToAnotherEngineListsItsImages() async throws {
        let environment = ViewModelTestEnvironment()
        let otherEngine = TestRuntimeEngine.makeUnreachable()
        let otherEngineKey = Settings.Indexing.EngineReference.key(for: otherEngine)
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [RecentRuntimeImage(imagePath: Fixtures.sampleImagePath)],
            otherEngineKey: [RecentRuntimeImage(imagePath: otherImagePath)],
        ]
        try enterImage(in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItemsTitle) { $0 == ContentPlaceholderViewModel.recentObjectsTitle }

        environment.documentState.selectionRouter.trigger(.switchEngine(otherEngine))

        let recentItems = try await nextValue(from: startPage.output.recentItems) { $0.first?.item == .image(path: self.otherImagePath) }
        #expect(recentItems.map(\.item) == [.image(path: otherImagePath)])
        #expect(startPage.viewModel.recentItemsTitle == ContentPlaceholderViewModel.recentImagesTitle)
    }

    // MARK: - Show All

    @Test("more recent objects than the default row count show the first eight and Show All")
    func moreThanEightShowEightAndShowAll() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects(recentObjects(count: 10), in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }
        #expect(ContentPlaceholderViewModel.defaultRecentRowCount == 8)
        #expect(recentItems.map(\.appearance.title) == (0 ..< 8).map { "Recent\($0)" })
        #expect(try await nextValue(from: startPage.output.showAllButton) == .showAll)
        #expect(ContentPlaceholderViewModel.ShowAllButton.showAll.title == "Show All")
    }

    @Test("no more recent objects than the default row count show them all with no button")
    func eightOrFewerShowNoButton() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects(recentObjects(count: 8), in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }
        #expect(recentItems.count == 8)
        #expect(try await nextValue(from: startPage.output.showAllButton) == .hidden)
    }

    @Test("Show All shows every recent object and becomes Show Less, which shows eight again")
    func showAllTogglesShowLess() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects(recentObjects(count: 10), in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 8 }

        startPage.showAllClicks.accept(())
        #expect(try await nextValue(from: startPage.output.recentItems).count == 10)
        #expect(try await nextValue(from: startPage.output.showAllButton) == .showLess)
        #expect(ContentPlaceholderViewModel.ShowAllButton.showLess.title == "Show Less")

        startPage.showAllClicks.accept(())
        #expect(try await nextValue(from: startPage.output.recentItems).count == 8)
        #expect(try await nextValue(from: startPage.output.showAllButton) == .showAll)
    }

    @Test("Show All stays on while the list changes, and goes off when the page shows again")
    func showAllStaysOnUntilThePageShowsAgain() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects(recentObjects(count: 9), in: environment)
        let startPage = makeStartPage(in: environment)
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 8 }
        startPage.showAllClicks.accept(())
        #expect(startPage.viewModel.recentItems.count == 9)

        recordRecentObjects(recentObjects(count: 10), in: environment)
        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 10 }
        #expect(startPage.viewModel.showAllButton == .showLess)

        startPage.pageAppearances.accept(())
        #expect(startPage.viewModel.recentItems.count == 8)
        #expect(startPage.viewModel.showAllButton == .showAll)
    }

    @Test("going from one empty tab to another starts the page over")
    func anotherEmptyTabStartsThePageOver() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects(recentObjects(count: 10), in: environment)
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: environment.documentState.editorArea.focusedPaneIdentifier)
        defer { withExtendedLifetime(startPage) {} }
        var startedOverCount = 0
        let disposeBag = DisposeBag()
        startPage.output.startedOver.emitOnNext { startedOverCount += 1 }.disposed(by: disposeBag)
        _ = try await nextValue(from: startPage.output.recentItems) { $0.count == 8 }
        startPage.showAllClicks.accept(())
        #expect(startPage.viewModel.showAllButton == .showLess)

        environment.documentState.selectionRouter.trigger(.newTab)

        #expect(startPage.viewModel.showAllButton == .showAll)
        #expect(startPage.viewModel.recentItems.count == 8)
        #expect(startedOverCount == 1)
    }

    // MARK: - Objects gone from their image

    /// How many times the page read its image's objects.
    @MainActor
    private final class ImageObjectsReads {
        var count = 0
    }

    @Test("a recent object its image no longer holds is not listed, and a nested one is found where it is")
    func objectGoneFromItsImageIsNotListed() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let kept = Fixtures.runtimeObject(name: "Kept")
        let nested = Fixtures.runtimeObject(name: "Outer.Nested")
        recordRecentObjects([Fixtures.runtimeObject(name: "Gone"), kept, nested], in: environment)
        let startPage = makeStartPage(
            in: environment,
            imageObjectsProvider: Self.imageObjects([kept, Fixtures.runtimeObject(name: "Outer", children: [nested])])
        )
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Kept", "Outer.Nested"])
    }

    @Test("an object of the image with the same name but another kind does not keep a recent object listed")
    func sameNameOfAnotherKindIsAnotherObject() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects([Fixtures.runtimeObject(name: "Shared", kind: .swift(.extension(.enum))), Fixtures.runtimeObject(name: "Other")], in: environment)
        let startPage = makeStartPage(
            in: environment,
            imageObjectsProvider: Self.imageObjects([Fixtures.runtimeObject(name: "Shared", kind: .swift(.type(.enum))), Fixtures.runtimeObject(name: "Other")])
        )
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Other"])
    }

    @Test("while the image's objects cannot be read, every recent object is listed")
    func unreadableImageListsEveryRecentObject() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        recordRecentObjects([Fixtures.runtimeObject(name: "Second"), Fixtures.runtimeObject(name: "First")], in: environment)
        let startPage = makeStartPage(in: environment, imageObjectsProvider: Self.unreadableImageObjects)
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Second", "First"])
    }

    @Test("an image page's start page leaves out recent objects its image no longer holds")
    func imagePageLeavesOutObjectsGoneFromItsImage() async throws {
        let environment = ViewModelTestEnvironment()
        let kept = Fixtures.runtimeObject(name: "Kept")
        recordRecentObjects([Fixtures.runtimeObject(name: "Gone"), kept], in: environment)
        let startPage = makeStartPage(
            in: environment,
            recentItemsSource: .objects(ofImageAt: Fixtures.sampleImagePath),
            imageObjectsProvider: Self.imageObjects([kept])
        )
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Kept"])
    }

    @Test("the image's objects are read once, not at every record nor at a full reload")
    func imageObjectsAreReadOnce() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.imageObjectsReads")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        try enterImage(in: environment)
        let first = Fixtures.runtimeObject(name: "First")
        let second = Fixtures.runtimeObject(name: "Second")
        let reads = ImageObjectsReads()
        let startPage = makeStartPage(in: environment, imageObjectsProvider: { _, _ in
            await MainActor.run { reads.count += 1 }
            return .objects([first, second])
        })
        defer { withExtendedLifetime(startPage) {} }
        recordRecentObjects([first], in: environment)
        _ = try await nextValue(from: startPage.output.recentItems) { $0.map(\.appearance.title) == ["First"] }

        recordRecentObjects([Fixtures.runtimeObject(name: "Gone"), second, first], in: environment)

        _ = try await nextValue(from: startPage.output.recentItems) { $0.map(\.appearance.title) == ["Second", "First"] }
        engine.dataChangeSubject.send(.fullReload(isReloadImageNodes: false))
        engine.imageDidIndexSubject.send(Fixtures.sampleImagePath)
        try await settleMainQueue()
        #expect(reads.count == 1)
    }

    @Test("an image not indexed yet lists every recent object, and only those it holds once it is indexed")
    func imageNotIndexedYetIsReadOnceIndexed() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.notIndexedYet")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        try enterImage(in: environment)
        let kept = Fixtures.runtimeObject(name: "Kept")
        recordRecentObjects([Fixtures.runtimeObject(name: "Gone"), kept], in: environment)
        let reads = ImageObjectsReads()
        let startPage = makeStartPage(in: environment, imageObjectsProvider: { _, _ in
            let readIndex = await MainActor.run {
                reads.count += 1
                return reads.count
            }
            return readIndex == 1 ? .notIndexed : .objects([kept])
        })
        defer { withExtendedLifetime(startPage) {} }
        _ = try await nextValue(from: startPage.output.recentItems) { $0.map(\.appearance.title) == ["Gone", "Kept"] }

        engine.imageDidIndexSubject.send(Fixtures.sampleImagePath)

        _ = try await nextValue(from: startPage.output.recentItems) { $0.map(\.appearance.title) == ["Kept"] }
        engine.imageDidIndexSubject.send(Fixtures.sampleImagePath)
        try await settleMainQueue()
        #expect(reads.count == 2)
    }

    @Test("an image page's start page lists nothing while its image is not indexed, then only the objects it holds")
    func imagePageWaitsForItsImageToBeIndexed() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.imagePageNotIndexedYet")
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let kept = Fixtures.runtimeObject(name: "Kept")
        recordRecentObjects([Fixtures.runtimeObject(name: "Gone"), kept], in: environment)
        let reads = ImageObjectsReads()
        let startPage = makeStartPage(
            in: environment,
            recentItemsSource: .objects(ofImageAt: Fixtures.sampleImagePath),
            imageObjectsProvider: { _, _ in
                let readIndex = await MainActor.run {
                    reads.count += 1
                    return reads.count
                }
                return readIndex == 1 ? .notIndexed : .objects([kept])
            }
        )
        defer { withExtendedLifetime(startPage) {} }
        try await waitUntil { reads.count == 1 }

        let listsBeforeIndexing = try await values(from: startPage.output.recentItems, during: 0.3)
        #expect(listsBeforeIndexing.allSatisfy { $0.isEmpty })

        engine.imageDidIndexSubject.send(Fixtures.sampleImagePath)

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }
        #expect(recentItems.map(\.appearance.title) == ["Kept"])
    }

    @Test("a specialization stays listed although the image's objects do not name it")
    func specializationStaysListed() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let generic = Fixtures.runtimeObject(name: "Generic", properties: .isGeneric)
        let specialized = Fixtures.runtimeObject(name: "Generic<Int>", properties: .isSpecialized)
        recordRecentObjects([specialized, Fixtures.runtimeObject(name: "Gone"), generic], in: environment)
        let startPage = makeStartPage(in: environment, imageObjectsProvider: Self.imageObjects([generic]))
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }

        #expect(recentItems.map(\.appearance.title) == ["Generic<Int>", "Generic"])
    }

    @Test("on a real engine an image page's start page leaves out an object its image does not have, reading the image once")
    func realEngineLeavesOutAMissingObject() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let missing = Fixtures.runtimeObject(name: "RuntimeViewerApplicationTestsMissingClass", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.appDefaults.recentRuntimeImagesByEngine = [
            engineKey(of: environment): [RecentRuntimeImage(imagePath: TestImages.libobjc, objects: [missing, RecentRuntimeImages.listedForm(of: nsObject)])],
        ]
        let reads = ImageObjectsReads()
        // The engine's own reading, counted: a read reports the image indexed, which must not start
        // another.
        let startPage = makeStartPage(
            in: environment,
            recentItemsSource: .objects(ofImageAt: TestImages.libobjc),
            imageObjectsProvider: { engine, imagePath in
                await MainActor.run { reads.count += 1 }
                return try await ContentPlaceholderViewModel.engineImageObjects(engine, imagePath)
            },
            interfaceProvider: nil
        )
        defer { withExtendedLifetime(startPage) {} }

        let recentItems = try await nextValue(from: startPage.output.recentItems, timeout: 60) { !$0.isEmpty }

        #expect(recentItems.map(\.item) == [.object(nsObject)])
        try await settleMainQueue()
        #expect(reads.count == 1)
    }

    // MARK: - Opening

    @Test("opening a recent object focuses the page's pane and shows the object in its tab")
    func openingFocusesThePaneAndShowsTheObject() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let documentState = environment.documentState
        let object = Fixtures.runtimeObject(name: "Opened")
        recordRecentObjects([object], in: environment)
        let pagePaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        #expect(documentState.editorArea.focusedPaneIdentifier != pagePaneIdentifier)
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: pagePaneIdentifier)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))
        // An object opens once its interface is found.
        try await waitUntil { environment.documentState.selectedRuntimeObject != nil }

        #expect(documentState.editorArea.focusedPaneIdentifier == pagePaneIdentifier)
        #expect(documentState.editorArea[pagePaneIdentifier]?.activeTab.object == object)
        #expect(documentState.selectedRuntimeObject == object)
    }

    @Test("opening in a new tab adds a tab to the page's pane")
    func openingInANewTabAddsATab() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let documentState = environment.documentState
        let object = Fixtures.runtimeObject(name: "Opened")
        recordRecentObjects([object], in: environment)
        let pagePaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: pagePaneIdentifier)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .newTab))
        // An object opens once its interface is found.
        try await waitUntil { environment.documentState.selectedRuntimeObject != nil }

        let pane = try #require(documentState.editorArea[pagePaneIdentifier])
        #expect(pane.tabs.count == 2)
        #expect(pane.activeTab.object == object)
    }

    @Test("opening in the next pane goes to the pane after the page's, wherever the focus was")
    func openingInTheNextPane() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let documentState = environment.documentState
        let object = Fixtures.runtimeObject(name: "Opened")
        recordRecentObjects([object], in: environment)
        let firstPaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        let secondPaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        let thirdPaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        #expect(Set([firstPaneIdentifier, secondPaneIdentifier, thirdPaneIdentifier]).count == 3)
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: firstPaneIdentifier)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .nextEditorPane))
        // An object opens once its interface is found.
        try await waitUntil { environment.documentState.selectedRuntimeObject != nil }

        let orderedPaneIdentifiers = documentState.editorArea.orderedPanes.map(\.id)
        let firstPaneIndex = try #require(orderedPaneIdentifiers.firstIndex(of: firstPaneIdentifier))
        let paneAfterFirst = orderedPaneIdentifiers[firstPaneIndex + 1]
        #expect(documentState.editorArea.focusedPaneIdentifier == paneAfterFirst)
        #expect(documentState.editorArea[paneAfterFirst]?.activeTab.object == object)
        #expect(documentState.editorArea[firstPaneIdentifier]?.activeTab.object == nil)
    }

    @Test("an object a tab shows already opens in that tab's form, children and all")
    func objectShownInATabOpensInThatForm() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let documentState = environment.documentState
        let specialized = Fixtures.runtimeObject(name: "Generic", children: [Fixtures.runtimeObject(name: "Generic<Int>")])
        documentState.selectionRouter.trigger(.open(specialized, in: .focusedTab))
        let shownTabIdentifier = documentState.editorArea.focusedPane.activeTab.id
        documentState.selectionRouter.trigger(.newTab)
        recordRecentObjects([specialized.withChildren([])], in: environment)
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: documentState.editorArea.focusedPaneIdentifier)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))
        // An object opens once its interface is found.
        try await waitUntil { environment.documentState.selectedRuntimeObject != nil }

        #expect(documentState.selectedRuntimeObject?.children.count == 1)
        let shownTab = try #require(documentState.editorArea.focusedPane.tabs.first { $0.id == shownTabIdentifier })
        #expect(shownTab.object?.children.count == 1)
    }

    @Test("an object a tab shows in another language still opens in that tab's form")
    func objectShownInAnotherLanguageOpensInThatForm() async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let documentState = environment.documentState
        let specialized = Fixtures.runtimeObject(name: "Generic", children: [Fixtures.runtimeObject(name: "Generic<Int>")])
        documentState.selectionRouter.trigger(.open(specialized, in: .focusedTab, interfaceLanguage: .swift))
        documentState.selectionRouter.trigger(.newTab)
        recordRecentObjects([specialized.withChildren([])], in: environment)
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: documentState.editorArea.focusedPaneIdentifier)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))
        // An object opens once its interface is found.
        try await waitUntil { environment.documentState.selectedRuntimeObject != nil }

        #expect(documentState.selectedRuntimeObject?.children.count == 1)
    }

    // MARK: - Opening after the window has moved on

    /// An interface that comes when the test says so: an image not indexed yet takes seconds to
    /// give one.
    @MainActor
    private final class HeldInterface {
        private(set) var isAsked = false

        private var continuation: CheckedContinuation<Void, Never>?

        func wait() async {
            isAsked = true
            await withCheckedContinuation { continuation = $0 }
        }

        func arrive() {
            continuation?.resume()
            continuation = nil
        }
    }

    /// Opens the one recent object of the focused pane's page, does `whileWaiting` before its
    /// interface comes, and lets it come. The codebase audit's CA.56.
    private func openRecentObject(in environment: ViewModelTestEnvironment, whileWaiting: () throws -> Void) async throws {
        try enterImage(in: environment)
        recordRecentObjects([Fixtures.runtimeObject(name: "Awaited")], in: environment)
        let heldInterface = HeldInterface()
        let startPage = makeStartPage(
            in: environment,
            editorPaneIdentifier: environment.documentState.editorArea.focusedPaneIdentifier,
            interfaceProvider: { object, options, answersClaimedRecords in
                await heldInterface.wait()
                return try await Self.interfaceForEveryObject(object, options, answersClaimedRecords)
            }
        )
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)
        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .focusedTab))
        try await waitUntil { heldInterface.isAsked }

        try whileWaiting()
        heldInterface.arrive()
        // The interface reaches the page through a task and the main queue.
        for _ in 0 ..< 5 {
            try await settleMainQueue()
        }
    }

    @Test("a recent object whose interface comes after the user opened something else leaves that on screen")
    func lateInterfaceLeavesWhatWasOpenedMeanwhile() async throws {
        let environment = ViewModelTestEnvironment()
        let documentState = environment.documentState
        let openedMeanwhile = Fixtures.runtimeObject(name: "OpenedMeanwhile")

        try await openRecentObject(in: environment) {
            documentState.selectionRouter.trigger(.open(openedMeanwhile, in: .focusedTab))
        }

        #expect(documentState.selectedRuntimeObject == openedMeanwhile)
        #expect(documentState.editorArea.focusedPane.activeTab.history.entries.count == 1)
    }

    @Test("a recent object whose interface comes after the window moved to another engine opens nothing there")
    func lateInterfaceOpensNothingOnAnotherEngine() async throws {
        let environment = ViewModelTestEnvironment()
        let documentState = environment.documentState
        let otherEngine = RuntimeEngine(source: .local, engineID: "ContentStartPageViewModelTests.movedTo")

        try await openRecentObject(in: environment) {
            documentState.selectionRouter.trigger(.switchEngine(otherEngine))
        }

        #expect(documentState.runtimeEngine === otherEngine)
        #expect(documentState.selectedRuntimeObject == nil)
        #expect(documentState.editorArea.hasShownNothing)
    }

    @Test("a recent object whose interface comes after the focus went to another pane still opens in the page's pane")
    func lateInterfaceOpensAfterAFocusChange() async throws {
        let environment = ViewModelTestEnvironment()
        let documentState = environment.documentState
        documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        let pagePaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        let otherPaneIdentifier = try #require(documentState.editorArea.orderedPanes.map(\.id).first { $0 != pagePaneIdentifier })

        try await openRecentObject(in: environment) {
            documentState.selectionRouter.trigger(.focusEditorPane(otherPaneIdentifier))
        }

        #expect(documentState.editorArea[pagePaneIdentifier]?.activeTab.object == Fixtures.runtimeObject(name: "Awaited"))
        #expect(documentState.editorArea.focusedPaneIdentifier == pagePaneIdentifier)
    }

    // MARK: - Opening an object that is gone

    /// Opens the one recent object of the page's pane, whose interface `interfaceProvider` gives,
    /// with the focus in another pane, and checks that the page reports it and nothing changes.
    private func expectOpeningReportsNotFound(interfaceProvider: @escaping ContentTextViewModel.InterfaceProvider) async throws {
        let environment = ViewModelTestEnvironment()
        try enterImage(in: environment)
        let documentState = environment.documentState
        recordRecentObjects([Fixtures.runtimeObject(name: "Gone")], in: environment)
        let pagePaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        documentState.selectionRouter.trigger(.newEditorPane(.onRight))
        let focusedPaneIdentifier = documentState.editorArea.focusedPaneIdentifier
        let startPage = makeStartPage(in: environment, editorPaneIdentifier: pagePaneIdentifier, interfaceProvider: interfaceProvider)
        defer { withExtendedLifetime(startPage) {} }
        let recentItem = try #require(try await nextValue(from: startPage.output.recentItems) { !$0.isEmpty }.first)
        async let notFound: Void = nextValue(from: startPage.output.runtimeObjectNotFound)
        try await settleMainQueue()

        startPage.recentItemOpenings.accept(.init(item: recentItem, destination: .newTab))

        try await notFound
        #expect(documentState.editorArea.focusedPaneIdentifier == focusedPaneIdentifier)
        #expect(documentState.editorArea[pagePaneIdentifier]?.tabs.count == 1)
        #expect(documentState.editorArea[pagePaneIdentifier]?.activeTab.object == nil)
        #expect(documentState.selectedRuntimeObject == nil)
    }

    @Test("opening a recent object the engine has no interface for reports it and opens nothing")
    func openingAnObjectWithoutInterfaceOpensNothing() async throws {
        try await expectOpeningReportsNotFound { _, _, _ in nil }
    }

    @Test("opening a recent object whose interface fails to come reports it and opens nothing")
    func openingAnObjectWhoseInterfaceFailsOpensNothing() async throws {
        try await expectOpeningReportsNotFound { _, _, _ in throw ProviderFailure() }
    }

    @Test("on a real engine opening an object its image does not have reports it, and one it has opens")
    func realEngineReportsAMissingObjectAndOpensAnExistingOne() async throws {
        let engine = try await TestRuntimeEngine.shared()
        let nsObject = try await engine.runtimeObject(named: "NSObject", kind: .objc(.type(.class)), in: TestImages.libobjc)
        let missing = Fixtures.runtimeObject(name: "RuntimeViewerApplicationTestsMissingClass", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        let documentState = environment.documentState
        let startPage = makeStartPage(in: environment, recentItemsSource: .objects(ofImageAt: TestImages.libobjc), imageObjectsProvider: nil, interfaceProvider: nil)
        defer { withExtendedLifetime(startPage) {} }
        let engineName = engine.source.description
        async let notFound: Void = nextValue(from: startPage.output.runtimeObjectNotFound, timeout: 60)
        try await settleMainQueue()

        startPage.recentItemOpenings.accept(.init(item: ContentStartPageItemCellViewModel(item: .object(missing), engineName: engineName, engineID: engine.engineID), destination: .focusedTab))

        try await notFound
        #expect(documentState.selectedRuntimeObject == nil)

        startPage.recentItemOpenings.accept(.init(item: ContentStartPageItemCellViewModel(item: .object(nsObject), engineName: engineName, engineID: engine.engineID), destination: .focusedTab))

        try await waitUntil(timeout: 60) { documentState.selectedRuntimeObject == nsObject }
    }
}

#endif
