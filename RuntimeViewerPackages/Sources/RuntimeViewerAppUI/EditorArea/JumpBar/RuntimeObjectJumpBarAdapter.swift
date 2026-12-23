#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import IDEKit
import RuntimeViewerAppCore
import AppKitPlus
import RuntimeViewerCore
import RuntimeViewerArchitectures

/// Puts the document's engines, images and objects in an editor pane's jump bar (proposal
/// `editor-jump-bar`), kept out of the view controller so it can be tested. IDEKit's
/// `EditorJumpBarAdapter` drives the control, AppKitPlus's `NSPopUpPathControl`; this one says
/// what its items are, what a choice opens and what a component's context menu copies.
///
/// The control shows the path to an item of the document's `EditorJumpBarItemStore`; the adapter
/// shows the pane's location by selecting the item at its end. What the pane shows is the tab's to
/// decide: a choice made in a menu reaches `choiceSelected`, and the path changes only when the
/// pane's location does. The control selects the chosen item itself before it reports it, so
/// IDEKit's adapter puts the location's item straight back
/// (`RuntimeViewerUsingAppKit/AGENTS.md`, *Filter fields, filter bars and pop-up paths*).
///
/// Only images and objects are chosen. The engine and the folders lead to them: their rows open
/// submenus, and choosing one selects nothing, so the menu stays until an image or an object is
/// chosen. An image is a document root — its row has no submenu, and with no object chosen the path
/// ends in "No Selection", whose menu lists the image's objects once they are read. An object's
/// nested types are listed inline under it, indented, as Xcode lists a file's symbols.
@MainActor
public final class RuntimeObjectJumpBarAdapter: NSObject {
    private let pathControlAdapter: EditorJumpBarAdapter<EditorJumpBarItem>

    private let itemStore: EditorJumpBarItemStore

    private var displayedLocation: EditorJumpBarLocation = .nothing

    private let choiceSelectedRelay = PublishRelay<EditorJumpBarChoice>()

    private let pathCopiedRelay = PublishRelay<String>()

    private let disposeBag = DisposeBag()

    /// The images and objects chosen in the jump bar's menus, with where the modifier keys held
    /// while choosing say to show them.
    public var choiceSelected: Signal<EditorJumpBarChoice> {
        choiceSelectedRelay.asSignal()
    }

    /// The text chosen to copy in a component's context menu (`contextMenu(for:)`), for the pane's
    /// view model to put on the pasteboard.
    public var pathCopied: Signal<String> {
        pathCopiedRelay.asSignal()
    }

    /// Whether the pane has the focus. An unfocused pane's path is drawn in the secondary label
    /// colour, as Xcode 27.2 draws it (`/Volumes/RE/Xcode/27.2-27B52/README.md`, "Editor jump
    /// bar"); the control asks for the colours as it rebuilds the path, so a change rebuilds it.
    public var isPaneFocused: Bool {
        get { pathControlAdapter.isPaneFocused }
        set { pathControlAdapter.isPaneFocused = newValue }
    }

    public init(pathControl: NSPopUpPathControl, itemStore: EditorJumpBarItemStore) {
        self.pathControlAdapter = EditorJumpBarAdapter(pathControl: pathControl)
        self.itemStore = itemStore
        super.init()
        pathControlAdapter.onSelectItem = { [weak self] item, modifierFlags in
            guard let self, let target = item.choiceTarget else { return }
            choiceSelectedRelay.accept(EditorJumpBarChoice(target: target, destination: SelectionRoute.Destination(listClickModifierFlags: modifierFlags)))
        }
        // The engine and the folders keep the menu open: they lead to what can be chosen.
        pathControlAdapter.shouldEnableSelection = { $0.choiceTarget != nil }
        // An object's nested types are listed inline under it; everything else opens a submenu.
        pathControlAdapter.shouldSeparateChildItems = { item in
            guard case .object = item.content else { return true }
            return false
        }
        pathControlAdapter.contextMenuProvider = { [weak self] item in
            guard let self else { return nil }
            return contextMenu(for: item)
        }
        applyTree()

        itemStore.treeRebuilt
            .emitOnNext { [weak self] in
                guard let self else { return }
                applyTree()
            }
            .disposed(by: disposeBag)

        itemStore.itemsMoved
            .emitOnNext { [weak self] in
                guard let self else { return }
                pathControlAdapter.invalidateContent()
            }
            .disposed(by: disposeBag)
    }

    /// Shows the path to `location`.
    public func show(_ location: EditorJumpBarLocation) {
        displayedLocation = location
        pathControlAdapter.display(itemStore.item(for: location))
    }

    /// The tree was made again: the root and the location's item are new objects.
    private func applyTree() {
        // The item first: setting the roots selects the displayed item again, which has to be the new one.
        pathControlAdapter.display(itemStore.item(for: displayedLocation))
        pathControlAdapter.setRootItems(itemStore.rootItems)
    }

    // MARK: - Context Menu

    /// A component's context menu, as the image list's: Copy Path — the path the jump bar shows
    /// (`EditorJumpBarItem.displayedPath`) — and Copy Full Path, each where the item has one.
    /// `nil` for the engine and a root that only groups its children, which have neither; the
    /// control then handles the click itself.
    func contextMenu(for item: EditorJumpBarItem) -> NSMenu? {
        var menuItems: [NSMenuItem] = []
        let displayedPath = item.displayedPath
        if !displayedPath.isEmpty {
            menuItems.append(copyMenuItem(titled: "Copy Path", copying: displayedPath))
        }
        if let fullPath = item.fullPath {
            menuItems.append(copyMenuItem(titled: "Copy Full Path", copying: fullPath))
        }
        guard !menuItems.isEmpty else { return nil }
        let menu = NSMenu()
        menu.items = menuItems
        return menu
    }

    private func copyMenuItem(titled title: String, copying text: String) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: #selector(copyMenuItemChosen(_:)), keyEquivalent: "")
        menuItem.target = self
        menuItem.representedObject = text
        menuItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        return menuItem
    }

    @objc private func copyMenuItemChosen(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        pathCopiedRelay.accept(text)
    }
}

#endif
