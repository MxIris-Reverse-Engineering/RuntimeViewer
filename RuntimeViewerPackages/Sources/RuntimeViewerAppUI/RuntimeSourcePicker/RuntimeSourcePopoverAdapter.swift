#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import IDEKit
import RuntimeViewerAppCore
import RuntimeViewerArchitectures
import RuntimeViewerCore

/// Lists the runtime sources in the picker's popover — Xcode's scheme popover, IDEKit's
/// `NavigationPopoverAdapter` — and reports what the user chose in it. Kept out of the window
/// controller so that it can be tested.
///
/// The rows come from `content`, which the window's view model works out: one header per host with
/// its sources under it, the source the window is on checked, and while that source's engine is gone,
/// a dimmed row for it on top. Below the list, as the popover's footer, sit Open File… and — while the
/// window is on a file that can be paired with a dependency cache — Dependency Cache, which
/// pushes a level listing the caches, the one in use checked, with Manage in Settings… below them.
///
/// How the popover looks, filters and takes its width from Xcode 27.2's scheme picker, and where it
/// departs from it, is the library's (`NavigationPopoverAdapter`). A choice is reported once the
/// popover has closed, as Xcode applies a scheme on close.
@MainActor
public final class RuntimeSourcePopoverAdapter {
    static let openFileTitle = "Open File…"

    static let dependencyCacheTitle = "Dependency Cache"

    static let manageDependencyCachesTitle = "Manage in Settings…"

    /// What one of the popover's rows stands for.
    enum Row: Hashable, Sendable {
        case source(engineIdentifier: String)
        case openFile
        /// Opens the level that lists the caches, so it is never a choice itself.
        case dependencyCaches
        case dependencyCacheChoice(RuntimeFile.DependencyCache?)
        case manageDependencyCaches
    }

    /// What the popover lists the next time it opens.
    public var content: RuntimeSourcePickerContent = .empty

    let popoverAdapter = NavigationPopoverAdapter<Row>()

    private let sourceSelectedRelay = PublishRelay<String>()

    private let openFileRequestedRelay = PublishRelay<Void>()

    private let dependencyCacheSelectedRelay = PublishRelay<RuntimeFile.DependencyCache?>()

    private let dependencyCacheSettingsRequestedRelay = PublishRelay<Void>()

    /// The chosen source's engine, by its identifier. The source the window is on already is
    /// reported too when chosen; switching to it is the view model's to skip.
    public var sourceSelected: Signal<String> {
        sourceSelectedRelay.asSignal()
    }

    /// Open File… was chosen.
    public var openFileRequested: Signal<Void> {
        openFileRequestedRelay.asSignal()
    }

    /// The dependency cache chosen for the window's file; `nil` for None.
    public var dependencyCacheSelected: Signal<RuntimeFile.DependencyCache?> {
        dependencyCacheSelectedRelay.asSignal()
    }

    /// Manage in Settings… was chosen.
    public var dependencyCacheSettingsRequested: Signal<Void> {
        dependencyCacheSettingsRequestedRelay.asSignal()
    }

    public init() {
        popoverAdapter.onSelectItem = { [weak self] row in
            guard let self else { return }
            report(row)
        }
        popoverAdapter.onSelectFooterItem = { [weak self] row in
            guard let self else { return }
            report(row)
        }
    }

    /// Opens the list below `picker`, or closes it when it is open already.
    public func showPopover(from picker: ToolbarPopoverPicker) {
        prepareContent()
        popoverAdapter.showPopover(from: picker)
    }

    /// Closes the list, if it is open.
    public func closePopover() {
        popoverAdapter.closePopover()
    }

    /// Hands `content` to the popover. As late as this so that the icons are those of the moment it opens.
    func prepareContent() {
        popoverAdapter.content = Self.popoverContent(for: content)
    }

    static func popoverContent(for content: RuntimeSourcePickerContent) -> NavigationPopoverContent<Row> {
        var sections = content.sections.map { section in
            NavigationPopoverContent<Row>.Section(title: section.title, items: section.sources.map(popoverItem))
        }
        if let disconnectedSource = content.disconnectedSource {
            sections.insert(NavigationPopoverContent.Section(items: [popoverItem(for: disconnectedSource)]), at: 0)
        }

        var footerItems = [NavigationPopoverContent<Row>.FooterItem(identifier: .openFile, title: openFileTitle)]
        if !content.dependencyCacheChoices.isEmpty {
            footerItems.append(NavigationPopoverContent.FooterItem(
                identifier: .dependencyCaches,
                title: dependencyCacheTitle,
                submenu: dependencyCacheLevel(for: content.dependencyCacheChoices)
            ))
        }
        return NavigationPopoverContent(sections: sections, footerItems: footerItems)
    }

    private static func popoverItem(for source: RuntimeSourcePickerContent.Source) -> NavigationPopoverContent<Row>.Item {
        NavigationPopoverContent.Item(
            identifier: .source(engineIdentifier: source.engineIdentifier),
            title: source.title,
            icon: source.icon?.image,
            isChecked: source.isCurrent,
            isEnabled: source.isEnabled
        )
    }

    private static func dependencyCacheLevel(for choices: [RuntimeSourcePickerContent.DependencyCacheChoice]) -> NavigationPopoverContent<Row> {
        NavigationPopoverContent(
            sections: [
                NavigationPopoverContent.Section(items: choices.map { choice in
                    NavigationPopoverContent.Item(
                        identifier: .dependencyCacheChoice(choice.dependencyCache),
                        title: choice.title,
                        isChecked: choice.isCurrent
                    )
                }),
            ],
            footerItems: [
                NavigationPopoverContent.FooterItem(identifier: .manageDependencyCaches, title: manageDependencyCachesTitle),
            ]
        )
    }

    private func report(_ row: Row) {
        switch row {
        case .source(let engineIdentifier):
            sourceSelectedRelay.accept(engineIdentifier)
        case .openFile:
            openFileRequestedRelay.accept(())
        case .dependencyCacheChoice(let dependencyCache):
            dependencyCacheSelectedRelay.accept(dependencyCache)
        case .manageDependencyCaches:
            dependencyCacheSettingsRequestedRelay.accept(())
        case .dependencyCaches:
            break
        }
    }
}

#endif
