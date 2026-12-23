#if os(iOS) || os(visionOS)

import UIKit
import RuntimeViewerUI
import RuntimeViewerAppCore
import RuntimeViewerArchitectures

/// Puts an editor pane's tabs on the iOS family's `TabStripView` (proposal `ios-editor-tab-strip`),
/// the counterpart of the Mac's `EditorTabBarAdapter`, kept out of the view controller so the strip
/// stays free of the app's types.
///
/// The pane's `TabBarSnapshot` decides what the strip shows; what the user does comes back as the
/// tab's `DocumentTabIdentifier`, which the view model turns into a route. A close only reports, so a close
/// the router turns down never shows; a drag moves the tab on drop and then reports the new order,
/// which the next snapshot confirms. Applying a snapshot reports nothing.
@MainActor
public final class EditorTabStripAdapter: NSObject {
    /// The strip, measured by `EditorTabStripMetrics`.
    public let tabStripView: TabStripView

    private let tabSelectedRelay = PublishRelay<DocumentTabIdentifier>()

    private let tabClosedRelay = PublishRelay<DocumentTabIdentifier>()

    private let tabsReorderedRelay = PublishRelay<[DocumentTabIdentifier]>()

    private let newTabClickedRelay = PublishRelay<Void>()

    /// Whether a snapshot has been applied: the first shows without animation.
    private var hasAppliedSnapshot = false

    /// A tab the user selected.
    public var tabSelected: Signal<DocumentTabIdentifier> {
        tabSelectedRelay.asSignal()
    }

    /// A tab the user closed.
    public var tabClosed: Signal<DocumentTabIdentifier> {
        tabClosedRelay.asSignal()
    }

    /// The tabs in the order a drag left them.
    public var tabsReordered: Signal<[DocumentTabIdentifier]> {
        tabsReorderedRelay.asSignal()
    }

    /// The add button at the strip's end.
    public var newTabClicked: Signal<Void> {
        newTabClickedRelay.asSignal()
    }

    /// The menu of a tab the user long-pressed. The pane's view controller builds it from
    /// `EditorPaneViewModel.commands(forTab:)`, because what a command does is the view model's.
    public var menuProvider: ((DocumentTabIdentifier) -> UIMenu?)?

    public override init() {
        tabStripView = TabStripView(metrics: Self.metrics)
        super.init()
        tabStripView.selectionHandler = { [weak self] identifier in
            guard let self, let tabIdentifier = identifier.base as? DocumentTabIdentifier else { return }
            tabSelectedRelay.accept(tabIdentifier)
        }
        tabStripView.closeHandler = { [weak self] identifier in
            guard let self, let tabIdentifier = identifier.base as? DocumentTabIdentifier else { return }
            tabClosedRelay.accept(tabIdentifier)
        }
        tabStripView.reorderHandler = { [weak self] identifiers in
            guard let self else { return }
            tabsReorderedRelay.accept(identifiers.compactMap { $0.base as? DocumentTabIdentifier })
        }
        tabStripView.addHandler = { [weak self] in
            guard let self else { return }
            newTabClickedRelay.accept(())
        }
        tabStripView.menuProvider = { [weak self] identifier in
            guard let self, let tabIdentifier = identifier.base as? DocumentTabIdentifier else { return nil }
            return menuProvider?(tabIdentifier)
        }
    }

    /// Shows `snapshot`: its tabs in its order, the active one selected. The first snapshot shows
    /// without animation.
    public func apply(_ snapshot: RuntimeTabBarSnapshot) {
        let items = snapshot.items.map { item in
            TabStripView.Item(identifier: AnyHashable(item.id), title: item.title, image: Self.image(for: item))
        }
        let selectedIdentifier = snapshot.items.indices.contains(snapshot.activeIndex)
            ? AnyHashable(snapshot.items[snapshot.activeIndex].id)
            : nil
        tabStripView.apply(items: items, selectedIdentifier: selectedIdentifier, animated: hasAppliedSnapshot)
        hasAppliedSnapshot = true
    }

    /// A tab's icon as it is drawn: an object's glyph as it is, an image's kind in the kind's own
    /// colour, as the Mac's tabs draw `coloredIcon` — never the strip's tint.
    private static func image(for item: RuntimeTabBarItem) -> UIImage? {
        switch item.icon {
        case .image(let kind)?:
            kind.icon.withTintColor(kind.iconColor, renderingMode: .alwaysOriginal)
        case .object(let kind)?:
            RuntimeTabIcon.object(kind).iconDescriptor.image
        case nil:
            nil
        }
    }

    /// The menu `commands` make for the tab `tabIdentifier`, each item sending its command through `handler`.
    public static func menu(
        for commands: [EditorTabCommand],
        title: String,
        handler: @escaping (EditorTabCommand) -> Void
    ) -> UIMenu? {
        guard !commands.isEmpty else { return nil }
        let closingCommands = commands.filter { !$0.isRuntimeObjectAction }
        let objectCommands = commands.filter(\.isRuntimeObjectAction)
        let makeAction = { (command: EditorTabCommand) in
            UIAction(title: command.menuTitle, image: command.menuImage) { _ in handler(command) }
        }
        var children: [UIMenuElement] = [UIMenu(options: .displayInline, children: closingCommands.map(makeAction))]
        if !objectCommands.isEmpty {
            children.append(UIMenu(options: .displayInline, children: objectCommands.map(makeAction)))
        }
        return UIMenu(title: title, children: children)
    }

    private static let metrics = TabStripView.Metrics(
        height: EditorTabStripMetrics.height,
        itemSpacing: EditorTabStripMetrics.itemSpacing,
        horizontalInset: EditorTabStripMetrics.horizontalInset,
        verticalInset: EditorTabStripMetrics.verticalInset,
        addButtonWidth: EditorTabStripMetrics.addButtonWidth,
        itemWidth: { itemCount, rowWidth in
            EditorTabStripMetrics.itemWidth(forItemCount: itemCount, rowWidth: rowWidth)
        }
    )
}

extension EditorTabCommand {
    /// Whether the command acts on the object the tab shows, which the menu lists apart from the
    /// commands that close tabs.
    fileprivate var isRuntimeObjectAction: Bool {
        if case .runtimeObjectAction = self { return true }
        return false
    }
}

#endif
