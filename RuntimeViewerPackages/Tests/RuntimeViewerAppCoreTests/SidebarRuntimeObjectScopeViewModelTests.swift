import Foundation
import Dependencies
import RuntimeViewerArchitectures
import RuntimeViewerCore
import RuntimeViewerSettings
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The scope popover edits what its image overrides of the global Filter Scope (proposal
/// `filter-scope-global`).
@Suite("Filter Scope popover")
@MainActor
struct SidebarRuntimeObjectScopeViewModelTests {
    private let environment = ViewModelTestEnvironment()

    private var settings: SettingsAccess { environment.settings }

    private var engineKey: String {
        Settings.Indexing.EngineReference.key(for: environment.documentState.runtimeEngine)
    }

    private struct Harness {
        let viewModel: SidebarRuntimeObjectScopeViewModel
        let router: MockRouter<SidebarRuntimeObjectRoute>
        let appRouter: MockRouter<AppRoute>
        let isSuspended: BehaviorRelay<Bool>
        let toggleKind = PublishRelay<RuntimeObjectKind>()
        let toggleGroup = PublishRelay<RuntimeObjectScope.KindGroup>()
        let setPropertyState = PublishRelay<(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)>()
        let revert = PublishRelay<Set<RuntimeObjectScope.Item>>()
        let revertAll = PublishRelay<Void>()
        let resume = PublishRelay<Void>()
        let showGlobalScope = PublishRelay<Void>()

        @MainActor
        func bind() -> SidebarRuntimeObjectScopeViewModel.Output {
            viewModel.transform(SidebarRuntimeObjectScopeViewModel.Input(
                toggleKind: toggleKind.asSignal(),
                toggleGroup: toggleGroup.asSignal(),
                setPropertyState: setPropertyState.asSignal(),
                revert: revert.asSignal(),
                revertAll: revertAll.asSignal(),
                resume: resume.asSignal(),
                showGlobalScope: showGlobalScope.asSignal()
            ))
        }
    }

    private func makeHarness(
        imagePath: String = Fixtures.sampleImagePath,
        isSuspended: Bool = false,
        availableKinds: Set<RuntimeObjectKind> = RuntimeObjectScope.allRepresentableKinds,
        availableProperties: RuntimeObject.Properties = []
    ) -> Harness {
        let router = MockRouter<SidebarRuntimeObjectRoute>()
        let appRouter = MockRouter<AppRoute>()
        let isSuspendedRelay = BehaviorRelay(value: isSuspended)
        let viewModel = withDependencies {
            $0.appRouter = appRouter
        } operation: {
            environment.make {
                SidebarRuntimeObjectScopeViewModel(
                    imagePath: imagePath,
                    isSuspended: isSuspendedRelay,
                    availableKinds: availableKinds,
                    availableProperties: availableProperties,
                    documentState: environment.documentState,
                    router: router
                )
            }
        }
        return Harness(viewModel: viewModel, router: router, appRouter: appRouter, isSuspended: isSuspendedRelay)
    }

    @Test("the popover shows the image's effective scope and marks what the image overrides")
    func showsEffectiveScopeAndOverriddenItems() async throws {
        settings.filterScope.global[.notExported] = .exclude
        settings.filterScope.updateOverride(
            forImageAt: Fixtures.sampleImagePath,
            engine: Settings.Indexing.EngineReference(engine: environment.documentState.runtimeEngine)
        ) { $0[.generic] = .only }
        let harness = makeHarness()
        let output = harness.bind()

        // At once: the popover decides which rows it has as it binds.
        #expect(harness.viewModel.scope[.notExported] == .exclude)
        #expect(harness.viewModel.scope[.generic] == .only)
        #expect(harness.viewModel.overriddenItems == [.property(.generic)])
        #expect(try await nextValue(from: output.canRevertAll) { _ in true })
        #expect(try await nextValue(from: output.imageName) { _ in true } == NavigationEntry.imageName(ofImageAt: Fixtures.sampleImagePath))
    }

    // MARK: - Rows

    @Test("the popover has the kinds and properties the image carries, and the properties something constrains")
    func rowsAreWhatTheImageCarries() {
        settings.filterScope.global[.cImported] = .exclude
        let viewModel = makeHarness(availableKinds: [.swift(.type(.class)), .swift(.type(.struct))], availableProperties: [.isGeneric]).viewModel

        #expect(viewModel.visibleKinds(in: .swift) == [.swift(.type(.class)), .swift(.type(.struct))])
        #expect(viewModel.visibleKinds(in: .c).isEmpty)
        #expect(viewModel.visibleProperties == [.generic, .cImported])
    }

    @Test("a property overridden to Any keeps its row, though it constrains nothing the image carries")
    func overriddenPropertyKeepsItsRow() {
        settings.filterScope.global[.cImported] = .exclude
        settings.filterScope.updateOverride(
            forImageAt: Fixtures.sampleImagePath,
            engine: Settings.Indexing.EngineReference(engine: environment.documentState.runtimeEngine)
        ) { $0[.cImported] = .any }

        #expect(makeHarness().viewModel.visibleProperties == [.cImported])
    }

    /// Unticking the last language group lists every kind, so the image overrides the kinds the
    /// global scope leaves out, none of which it carries.
    @Test("a language group the image carries nothing of has a row while the image overrides its kinds")
    func overriddenGroupKeepsItsRow() {
        settings.filterScope.global.toggleGroup(.c)
        settings.filterScope.global.toggleGroup(.cPlusPlus)
        settings.filterScope.global.toggleGroup(.objectiveC)
        let swiftKinds: Set<RuntimeObjectKind> = [.swift(.type(.class))]
        let harness = makeHarness(availableKinds: swiftKinds)
        _ = harness.bind()
        harness.toggleGroup.accept(.swift)
        #expect(!harness.viewModel.scope.isActive)

        let reopenedViewModel = makeHarness(availableKinds: swiftKinds).viewModel

        #expect(reopenedViewModel.visibleKinds(in: .c) == [.c(.struct), .c(.union)])
        #expect(reopenedViewModel.visibleKinds(in: .swift) == swiftKinds, "a group the image carries lists only what it carries")
    }

    // MARK: - Edits

    /// The group's checkbox is unticked while none of the kinds shown is listed; Class Category, which
    /// the image has none of and the popover does not show, still is.
    @Test("ticking a group whose shown kinds are all left out lists them, whatever its other kinds are")
    func tickingAGroupListsItsShownKinds() {
        settings.filterScope.global.toggleKind(.objc(.type(.class)))
        settings.filterScope.global.toggleKind(.objc(.type(.protocol)))
        let harness = makeHarness(availableKinds: [.objc(.type(.class)), .objc(.type(.protocol))])
        _ = harness.bind()

        harness.toggleGroup.accept(.objectiveC)

        #expect(harness.viewModel.scope.includes(.objc(.type(.class))))
        #expect(harness.viewModel.scope.includes(.objc(.type(.protocol))))
    }

    @Test("an edit is the image's override, and the global scope stays")
    func editIsRecordedAsOverride() {
        settings.filterScope.global[.notExported] = .exclude
        let global = settings.filterScope.global
        let harness = makeHarness()
        _ = harness.bind()

        harness.toggleKind.accept(.swift(.type(.class)))
        harness.toggleGroup.accept(.c)
        harness.setPropertyState.accept((.notExported, .any))

        #expect(settings.filterScope.global == global)
        #expect(settings.filterScope.imageOverrides.map(\.imagePath) == [Fixtures.sampleImagePath])
        #expect(harness.viewModel.overriddenItems == [
            .kind(.swift(.type(.class))), .kind(.c(.struct)), .kind(.c(.union)), .property(.notExported),
        ])
        #expect(harness.viewModel.scope == settings.filterScope.effectiveScope(forImageAt: Fixtures.sampleImagePath, engineKey: engineKey))
    }

    @Test("reverting puts items, or all of them, back on the global scope")
    func revertingFollowsTheGlobalScopeAgain() async throws {
        settings.filterScope.global[.notExported] = .exclude
        let harness = makeHarness()
        let output = harness.bind()
        harness.toggleGroup.accept(.c)
        harness.setPropertyState.accept((.notExported, .any))
        harness.setPropertyState.accept((.generic, .only))

        harness.revert.accept([.kind(.c(.struct)), .kind(.c(.union))])
        #expect(harness.viewModel.overriddenItems == [.property(.notExported), .property(.generic)])
        #expect(harness.viewModel.scope.includes(.c(.struct)))

        harness.revertAll.accept(())
        #expect(settings.filterScope.imageOverrides.isEmpty)
        #expect(harness.viewModel.scope == settings.filterScope.global)
        #expect(try await nextValue(from: output.canRevertAll) { _ in true } == false)
    }

    @Test("a change made in Settings while the popover is open shows")
    func settingsChangeShows() async throws {
        let harness = makeHarness()
        let output = harness.bind()

        settings.filterScope.global[.cImported] = .exclude

        #expect(try await nextValue(from: output.scope) { $0.isActive }[.cImported] == .exclude)
    }

    @Test("Resume ends a suspension and changes nothing else")
    func resumeEndsTheSuspension() async throws {
        settings.filterScope.global[.notExported] = .exclude
        let filterScope = settings.filterScope
        let harness = makeHarness(isSuspended: true)
        let output = harness.bind()
        #expect(try await nextValue(from: output.isSuspended) { _ in true })

        harness.resume.accept(())

        #expect(!harness.isSuspended.value)
        #expect(settings.filterScope == filterScope)
    }

    @Test("any change made in the popover ends a suspension", arguments: ["toggle a kind", "toggle a group", "set a property", "revert", "revert all"])
    func changeEndsTheSuspension(change: String) {
        let harness = makeHarness(isSuspended: true)
        _ = harness.bind()

        switch change {
        case "toggle a kind": harness.toggleKind.accept(.swift(.type(.class)))
        case "toggle a group": harness.toggleGroup.accept(.swift)
        case "set a property": harness.setPropertyState.accept((.generic, .only))
        case "revert": harness.revert.accept([.property(.generic)])
        default: harness.revertAll.accept(())
        }

        #expect(!harness.isSuspended.value)
    }

    @Test("Global Scope… closes the popover, then opens the settings page")
    func globalScopeOpensSettings() throws {
        let harness = makeHarness()
        _ = harness.bind()

        harness.showGlobalScope.accept(())

        #expect(harness.router.triggeredRoutes.count == 1)
        guard case .dismissScope? = harness.router.triggeredRoutes.first else {
            Issue.record("expected the popover to close, got \(harness.router.triggeredRoutes)")
            return
        }
        guard case .settingsPage(.filterScope)? = harness.appRouter.triggeredRoutes.first else {
            Issue.record("expected the Filter Scope page, got \(harness.appRouter.triggeredRoutes)")
            return
        }
    }
}
