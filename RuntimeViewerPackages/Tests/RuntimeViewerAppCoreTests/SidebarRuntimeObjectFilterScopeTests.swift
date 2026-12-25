import Foundation
import RuntimeViewerArchitectures
import RuntimeViewerCore
import RuntimeViewerSettings
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The object list filters by its image's effective Filter Scope — the global one and what the image
/// overrides of it — until a reveal suspends that; the bookmark page takes none (proposal
/// `filter-scope-global`). The Match Case toggle is remembered for every image (proposal
/// `filter-scope-memory`).
@Suite("Sidebar Filter Scope")
@MainActor
struct SidebarRuntimeObjectFilterScopeTests {
    private let router = MockRouter<SidebarRuntimeObjectRoute>()

    private var excludingNotExported: RuntimeObjectScope {
        var scope = RuntimeObjectScope()
        scope[.notExported] = .exclude
        return scope
    }

    // MARK: - The effective scope

    @Test("a page starts with the global scope, and with the image's override where it has one")
    func pageStartsWithEffectiveScope() async throws {
        let harness = try await Harness.make()
        harness.settings.filterScope.global = excludingNotExported
        harness.updateOverride(ofImageAt: TestImages.libobjc) { $0[.generic] = .only }

        let libobjcViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        let foundationViewModel = try harness.makeListViewModel(imagePath: TestImages.foundation, router: router)
        defer { withExtendedLifetime((libobjcViewModel, foundationViewModel)) {} }

        // Read at once, before anything the settings report could have arrived: the first reload
        // filters by it.
        var libobjcScope = excludingNotExported
        libobjcScope[.generic] = .only
        #expect(libobjcViewModel.scope == libobjcScope)
        #expect(foundationViewModel.scope == excludingNotExported, "another image picked up libobjc's override")
    }

    @Test("an open page follows the global scope, but for the items its image overrides")
    func openPageFollowsTheGlobalScope() async throws {
        let harness = try await Harness.make()
        harness.updateOverride(ofImageAt: TestImages.libobjc) { $0[.cImported] = .exclude }
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }

        harness.settings.filterScope.global[.notExported] = .exclude
        harness.settings.filterScope.global[.cImported] = .only

        let followedScope = try await nextValue(from: listViewModel.$scope) { $0[.notExported] == .exclude }
        #expect(followedScope[.cImported] == .exclude)
    }

    @Test("an override set in one window filters the image's list in another, and no other image's")
    func overrideReachesEveryWindowOnTheImage() async throws {
        let harness = try await Harness.make()
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        let otherWindowViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        let foundationViewModel = try harness.makeListViewModel(imagePath: TestImages.foundation, router: router)
        defer { withExtendedLifetime((listViewModel, otherWindowViewModel, foundationViewModel)) {} }

        harness.updateOverride(ofImageAt: TestImages.libobjc) { $0[.notExported] = .exclude }

        #expect(try await nextValue(from: listViewModel.$scope) { $0.isActive } == excludingNotExported)
        #expect(try await nextValue(from: otherWindowViewModel.$scope) { $0.isActive } == excludingNotExported)
        #expect(foundationViewModel.scope == RuntimeObjectScope(), "a page on another image followed")
    }

    // MARK: - Suspension

    @Test("a reveal suspends the scope and leaves the settings alone")
    func revealSuspendsTheScope() async throws {
        let harness = try await Harness.make()
        harness.settings.filterScope.global = excludingNotExported
        harness.updateOverride(ofImageAt: TestImages.libobjc) { $0[.generic] = .only }
        let filterScope = harness.settings.filterScope
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }

        listViewModel.suspendFiltering()

        #expect(listViewModel.isScopeSuspended)
        #expect(listViewModel.scope == RuntimeObjectScope(), "the list has to be whole by the time the call returns")
        #expect(harness.settings.filterScope == filterScope)

        // A page opened anew filters again.
        let reopenedViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(reopenedViewModel) {} }
        #expect(reopenedViewModel.scope == filterScope.effectiveScope(forImageAt: TestImages.libobjc, engineKey: harness.engineReference.key))
    }

    @Test("a reveal with no scope on suspends nothing")
    func revealWithoutScopeSuspendsNothing() async throws {
        let harness = try await Harness.make()
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }

        listViewModel.suspendFiltering()

        #expect(!listViewModel.isScopeSuspended)
    }

    @Test("ending the suspension brings the scope back")
    func endingTheSuspensionBringsTheScopeBack() async throws {
        let harness = try await Harness.make()
        harness.settings.filterScope.global = excludingNotExported
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }
        listViewModel.suspendFiltering()

        // What the scope popover does: it ends the suspension through the relay the page hands it.
        listViewModel.$isScopeSuspended.accept(false)

        #expect(listViewModel.scope == excludingNotExported)
    }

    @Test("a change of the image's effective scope ends the suspension, and a change it does not feel leaves it")
    func effectiveScopeChangeEndsTheSuspension() async throws {
        let harness = try await Harness.make()
        harness.settings.filterScope.global = excludingNotExported
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }
        listViewModel.suspendFiltering()

        harness.updateOverride(ofImageAt: TestImages.foundation) { $0[.generic] = .only }
        try await settleMainQueue()
        #expect(listViewModel.isScopeSuspended, "another image's override ended it")
        #expect(listViewModel.scope == RuntimeObjectScope())

        harness.settings.filterScope.global[.cImported] = .exclude
        let resumedScope = try await nextValue(from: listViewModel.$scope) { $0.isActive }
        #expect(!listViewModel.isScopeSuspended)
        #expect(resumedScope == harness.settings.filterScope.global)
    }

    // MARK: - The bookmark page

    @Test("the bookmark page takes no scope, so its bookmarks can always be moved")
    func bookmarkPageTakesNoScope() async throws {
        let harness = try await Harness.make()
        harness.settings.filterScope.global = excludingNotExported
        let bookmarkViewModel = try harness.makeBookmarkViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(bookmarkViewModel) {} }
        let output = bookmarkViewModel.transform(SidebarRuntimeObjectBookmarkViewModel.Input(moveBookmark: .empty(), removeBookmark: .empty()))
        _ = try await nextValue(from: bookmarkViewModel.$loadState) { $0 == .loaded }

        harness.updateOverride(ofImageAt: TestImages.libobjc) { $0[.generic] = .only }
        try await settleMainQueue()

        #expect(bookmarkViewModel.scope == RuntimeObjectScope())
        #expect(!bookmarkViewModel.isFiltering)
        #expect(try await nextValue(from: output.isMoveBookmarkEnabled) { _ in true })
    }

    // MARK: - Match Case

    @Test("a page starts with the Match Case toggle as it was last left, and remembers a toggle")
    func matchCaseIsRemembered() async throws {
        let harness = try await Harness.make()
        harness.environment.appDefaults.isRuntimeObjectFilterCaseSensitive = true
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }
        #expect(listViewModel.isSearchCaseSensitive)

        // The toggle starts where the view model is, as the view sets it.
        let matchCaseRelay = BehaviorRelay(value: listViewModel.isSearchCaseSensitive)
        _ = listViewModel.transform(Self.input(isSearchCaseSensitive: matchCaseRelay.asDriver()))

        matchCaseRelay.accept(false)

        _ = try await nextValue(from: listViewModel.$isSearchCaseSensitive) { !$0 }
        #expect(harness.environment.appDefaults.isRuntimeObjectFilterCaseSensitive == false)
    }

    @Test("a page without the toggle leaves the remembered Match Case alone")
    func pageWithoutToggleLeavesMatchCaseAlone() async throws {
        let harness = try await Harness.make()
        harness.environment.appDefaults.isRuntimeObjectFilterCaseSensitive = true
        let listViewModel = try harness.makeListViewModel(imagePath: TestImages.libobjc, router: router)
        defer { withExtendedLifetime(listViewModel) {} }

        _ = listViewModel.transform(Self.input(isSearchCaseSensitive: .just(false)))

        _ = try await nextValue(from: listViewModel.$isSearchCaseSensitive) { !$0 }
        #expect(harness.environment.appDefaults.isRuntimeObjectFilterCaseSensitive)
    }

    // MARK: - Helpers

    private static func input(isSearchCaseSensitive: Driver<Bool>) -> SidebarRuntimeObjectViewModel.Input {
        SidebarRuntimeObjectViewModel.Input(
            runtimeObjectClicked: .empty(),
            runtimeObjectOpenedInNewTab: .empty(),
            loadImageClicked: .empty(),
            filter: .just(.empty),
            isSearchCaseSensitive: isSearchCaseSensitive
        )
    }

    @MainActor
    private struct Harness {
        let engine: RuntimeEngine
        let environment: ViewModelTestEnvironment
        let imageTree: RuntimeImageNode

        var settings: SettingsAccess { environment.settings }

        var engineReference: Settings.Indexing.EngineReference {
            Settings.Indexing.EngineReference(engine: engine)
        }

        static func make() async throws -> Harness {
            let engine = try await TestRuntimeEngine.shared()
            return Harness(
                engine: engine,
                environment: ViewModelTestEnvironment(runtimeEngine: engine),
                imageTree: Fixtures.imageTree(rootName: "Others", imagePaths: [TestImages.libobjc, TestImages.foundation])
            )
        }

        func updateOverride(ofImageAt imagePath: String, _ body: (inout RuntimeObjectScope) -> Void) {
            settings.filterScope.updateOverride(forImageAt: imagePath, engine: engineReference, body)
        }

        func makeListViewModel(imagePath: String, router: MockRouter<SidebarRuntimeObjectRoute>) throws -> SidebarRuntimeObjectListViewModel {
            let leaf = try #require(imageTree.leaf(forImagePath: imagePath))
            return environment.make {
                SidebarRuntimeObjectListViewModel(imageNode: leaf, documentState: environment.documentState, router: router)
            }
        }

        func makeBookmarkViewModel(imagePath: String, router: MockRouter<SidebarRuntimeObjectRoute>) throws -> SidebarRuntimeObjectBookmarkViewModel {
            let leaf = try #require(imageTree.leaf(forImagePath: imagePath))
            return environment.make {
                SidebarRuntimeObjectBookmarkViewModel(imageNode: leaf, documentState: environment.documentState, router: router)
            }
        }
    }
}
