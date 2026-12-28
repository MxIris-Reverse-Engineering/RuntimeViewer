import Foundation
import MemberwiseInit
import RuntimeViewerArchitectures
import RuntimeViewerCore
import RuntimeViewerSettings

/// One image's Filter Scope, in the popover the sidebar's scope button opens (proposal
/// `filter-scope-global`).
///
/// It shows the scope the image's list is filtered by — the global one, with the items the image
/// overrides replaced — and marks the overridden items. A change is recorded as the image's override,
/// or takes the override away when it sets the global value again; reverting an item, or all of them,
/// puts it back on the global scope. Everything goes to the settings, which the image's list follows
/// in every window, so there is no Apply or Cancel: closing the popover just dismisses it. Global
/// Scope… closes it and opens Settings › Filter Scope.
///
/// While a reveal has suspended the scope the popover says so. Resuming ends that, and so does any
/// change made here: whoever sets a filter means it to filter.
public final class SidebarRuntimeObjectScopeViewModel: ViewModel<SidebarRuntimeObjectRoute> {
    @MemberwiseInit(.public)
    public struct Input {
        public let toggleKind: Signal<RuntimeObjectKind>
        public let toggleGroup: Signal<RuntimeObjectScope.KindGroup>
        public let setPropertyState: Signal<(RuntimeObjectScope.Property, RuntimeObjectScope.PropertyState)>
        public let revert: Signal<Set<RuntimeObjectScope.Item>>
        public let revertAll: Signal<Void>
        public let resume: Signal<Void>
        public let showGlobalScope: Signal<Void>
    }

    public struct Output {
        /// The image's name.
        public let imageName: Driver<String>
        /// The scope the image's list is filtered by, suspended or not.
        public let scope: Driver<RuntimeObjectScope>
        /// The items the image overrides.
        public let overriddenItems: Driver<Set<RuntimeObjectScope.Item>>
        /// Whether the image overrides any item.
        public let canRevertAll: Driver<Bool>
        /// Whether a reveal has suspended the scope.
        public let isSuspended: Driver<Bool>
    }

    /// The image, as the sidebar's image tree spells its path.
    public let imagePath: String

    /// The list's own relay (`SidebarRuntimeObjectViewModel.isScopeSuspended`).
    private let isSuspended: BehaviorRelay<Bool>

    /// The scope the image's list is filtered by now.
    @RxObserved public private(set) var scope: RuntimeObjectScope = .init()

    /// The items the image overrides now.
    @RxObserved public private(set) var overriddenItems: Set<RuntimeObjectScope.Item> = []

    /// See `visibleKinds(in:)`.
    private var visibleKindsByGroup: [RuntimeObjectScope.KindGroup: Set<RuntimeObjectKind>] = [:]

    /// The properties the popover has a row for: those an object of the image
    /// carries, those the scope constrains and those the image overrides. A
    /// scope can constrain a property no object carries yet, such as Not
    /// Exported before background indexing has ruled on the image's types;
    /// hidden, that row would empty the list with nothing on screen to say why,
    /// and nothing to undo it with. And a property the image overrides to Any
    /// constrains nothing, but only its row can revert it.
    ///
    /// Settled as the popover opens, like `visibleKinds(in:)`.
    public private(set) var visibleProperties: Set<RuntimeObjectScope.Property> = []

    /// - Parameters:
    ///   - availableKinds: Which kinds appear in the image.
    ///   - availableProperties: Which `RuntimeObject.Properties` bits occur in it.
    public init(
        imagePath: String,
        isSuspended: BehaviorRelay<Bool>,
        availableKinds: Set<RuntimeObjectKind>,
        availableProperties: RuntimeObject.Properties,
        documentState: DocumentState,
        router: any Router<SidebarRuntimeObjectRoute>
    ) {
        self.imagePath = imagePath
        self.isSuspended = isSuspended
        super.init(documentState: documentState, router: router)

        // At once: which rows the popover has is settled here, and what they show as it binds.
        readSettings()
        for group in RuntimeObjectScope.KindGroup.allCases {
            let carriedKinds = availableKinds.intersection(group.kinds)
            visibleKindsByGroup[group] = carriedKinds.isEmpty
                ? Set(group.kinds.filter { overriddenItems.contains(.kind($0)) })
                : carriedKinds
        }
        visibleProperties = Set(RuntimeObjectScope.Property.allCases.filter { property in
            !availableProperties.isDisjoint(with: property.flags)
                || scope[property] != .any
                || overriddenItems.contains(.property(property))
        })
        settings.filterScopeSettingsObservable()
            .subscribeOnNext { [weak self] _ in
                guard let self else { return }
                readSettings()
            }
            .disposed(by: rx.disposeBag)
    }

    /// The kinds of a language group the popover has a checkbox for: those the
    /// image carries. A group it carries nothing of is left out, unless the
    /// image overrides some of its kinds — unticking the last group ticked
    /// lists every kind, so it can override kinds the global scope leaves out
    /// and the image has none of. Then it has the overridden ones: without a
    /// row there would be nothing to revert them by but Revert All.
    ///
    /// Settled as the popover opens, so no row comes or goes under the pointer.
    public func visibleKinds(in group: RuntimeObjectScope.KindGroup) -> Set<RuntimeObjectKind> {
        visibleKindsByGroup[group, default: []]
    }

    public func transform(_ input: Input) -> Output {
        input.toggleKind
            .emitOnNext { [weak self] kind in
                guard let self else { return }
                updateScope { $0.toggleKind(kind) }
            }
            .disposed(by: rx.disposeBag)

        input.toggleGroup
            .emitOnNext { [weak self] group in
                guard let self else { return }
                let visibleKinds = visibleKinds(in: group)
                updateScope { $0.toggleGroup(group, showing: visibleKinds) }
            }
            .disposed(by: rx.disposeBag)

        input.setPropertyState
            .emitOnNext { [weak self] property, state in
                guard let self else { return }
                updateScope { $0[property] = state }
            }
            .disposed(by: rx.disposeBag)

        input.revert
            .emitOnNext { [weak self] items in
                guard let self else { return }
                changeFilterScope { $0.revert(items, forImageAt: self.imagePath, engineKey: self.engine.key) }
            }
            .disposed(by: rx.disposeBag)

        input.revertAll
            .emitOnNext { [weak self] in
                guard let self else { return }
                changeFilterScope { $0.removeOverride(forImageAt: self.imagePath, engineKey: self.engine.key) }
            }
            .disposed(by: rx.disposeBag)

        input.resume
            .emitOnNext { [weak self] in
                guard let self else { return }
                resume()
            }
            .disposed(by: rx.disposeBag)

        // The settings window is opened by the app, not by a click outside the popover, so the
        // popover is closed first rather than left to its transient behaviour.
        input.showGlobalScope
            .emitOnNext { [weak self] in
                guard let self else { return }
                router.trigger(.dismissScope)
                appRouter.trigger(.settingsPage(.filterScope))
            }
            .disposed(by: rx.disposeBag)

        return Output(
            imageName: .just(NavigationEntry.imageName(ofImageAt: imagePath)),
            scope: $scope.asDriver(),
            overriddenItems: $overriddenItems.asDriver(),
            canRevertAll: $overriddenItems.asDriver().map { !$0.isEmpty },
            isSuspended: isSuspended.asDriver()
        )
    }

    private var engine: Settings.Indexing.EngineReference {
        Settings.Indexing.EngineReference(engine: documentState.runtimeEngine)
    }

    private func updateScope(_ body: (inout RuntimeObjectScope) -> Void) {
        let engine = engine
        changeFilterScope { $0.updateOverride(forImageAt: imagePath, engine: engine, body) }
    }

    /// Changes the settings and ends a suspension. The popover's own state is read back at once: the
    /// settings report a change a main-queue turn later, and a checkbox the click has moved on to
    /// another state would show that one until then.
    private func changeFilterScope(_ body: (inout Settings.FilterScopeSettings) -> Void) {
        var filterScope = settings.filterScope
        body(&filterScope)
        if filterScope != settings.filterScope {
            settings.filterScope = filterScope
        }
        readSettings()
        resume()
    }

    private func readSettings() {
        let engineKey = Settings.Indexing.EngineReference.key(for: documentState.runtimeEngine)
        let effectiveScope = settings.filterScope.effectiveScope(forImageAt: imagePath, engineKey: engineKey)
        if scope != effectiveScope {
            scope = effectiveScope
        }
        let overriddenItems = settings.filterScope.override(forImageAt: imagePath, engineKey: engineKey)?.overriddenItems ?? []
        if self.overriddenItems != overriddenItems {
            self.overriddenItems = overriddenItems
        }
    }

    private func resume() {
        guard isSuspended.value else { return }
        isSuspended.accept(false)
    }
}
