import AppKit
import AppKitPlus
import Foundation
import Testing
import RxSwift
import RuntimeViewerArchitectures
@testable import IDEKit
import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport
@testable import RuntimeViewerAppUI

/// The adapter that puts an editor pane's tabs on AppKitPlus's `NSTabBar` (proposal
/// `appkitplus-tab-bar`). The bar is a real one, off screen. What the user does is made the way the
/// bar makes it — it changes its items or its selection first, then tells its delegate — because
/// its mouse tracking cannot run in a test.
@Suite("Editor tab bar adapter")
@MainActor
struct EditorTabBarAdapterTests {
    // MARK: - Fixtures

    private let tabBar = NSTabBar()

    private let adapter: EditorTabBarAdapter<DocumentTabIdentifier, RuntimeTabIcon>

    private let firstTabIdentifier = DocumentTabIdentifier()

    private let secondTabIdentifier = DocumentTabIdentifier()

    private let thirdTabIdentifier = DocumentTabIdentifier()

    init() {
        adapter = EditorTabBarAdapter(tabBar: tabBar) { icon in
            switch icon {
            case .object(let kind): RuntimeObjectIcon.icon(for: kind, size: 16)
            case .image(let kind): kind.coloredIcon
            }
        }
    }

    private func row(_ tabIdentifier: DocumentTabIdentifier, _ title: String, icon: RuntimeTabIcon? = nil) -> RuntimeTabBarItem {
        RuntimeTabBarItem(id: tabIdentifier, title: title, icon: icon)
    }

    /// Three tabs, the second active.
    private var threeTabs: RuntimeTabBarSnapshot {
        RuntimeTabBarSnapshot(items: [row(firstTabIdentifier, "First"), row(secondTabIdentifier, "Second"), row(thirdTabIdentifier, "Third")], activeIndex: 1)
    }

    /// Every element `signal` emits from now on, read after the fact.
    /// Records what `install` hands its closure to reports.
    private func record<Element>(_ install: (@escaping (Element) -> Void) -> Void) -> () -> [Element] {
        let recorded = Recorded<Element>()
        install { recorded.elements.append($0) }
        return { recorded.elements }
    }

    private final class Recorded<Element> {
        var elements: [Element] = []
    }

    /// The user closes `item` with its close button: the bar takes it out, selects the tab after
    /// it — the one before it when it was the last — when it was selected, then tells its
    /// delegate about the close and the selection, in that order (`_tabBarCloseItemInteractively`).
    private func closeAsTheUserDoes(_ item: NSTabBarItem) {
        let index = tabBar.items.firstIndex { $0 === item }!
        let wasSelected = tabBar.selectedItem === item
        var nextSelectedItem: NSTabBarItem?
        if wasSelected, tabBar.items.count > 1 {
            nextSelectedItem = index == tabBar.items.count - 1 ? tabBar.items[index - 1] : tabBar.items[index + 1]
        }
        tabBar.removeItem(item, animated: false)
        if let nextSelectedItem {
            tabBar.selectedItem = nextSelectedItem
        }
        tabBar.delegate?.tabBar?(tabBar, didClose: item)
        if let nextSelectedItem, tabBar.selectedItem === nextSelectedItem {
            tabBar.delegate?.tabBar?(tabBar, didSelect: nextSelectedItem)
        }
    }

    private static let rightClick = NSEvent.mouseEvent(
        with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1
    )!

    // MARK: - Snapshots

    @Test("A snapshot shows one tab per row, in its order")
    func applyingSnapshotShowsOneItemPerTabInOrder() {
        adapter.apply(threeTabs)

        #expect(tabBar.items.map(\.title) == ["First", "Second", "Third"])
    }

    @Test("A snapshot selects its active tab")
    func applyingSnapshotSelectsTheActiveTab() {
        adapter.apply(threeTabs)

        #expect(tabBar.selectedItem === tabBar.items[1])
    }

    @Test("A tab keeps its item across snapshots, which change its title in place")
    func reapplyingSnapshotKeepsEachTabsItem() {
        adapter.apply(threeTabs)
        let firstItem = tabBar.items[0]
        let secondItem = tabBar.items[1]

        adapter.apply(RuntimeTabBarSnapshot(items: [row(secondTabIdentifier, "Renamed"), row(firstTabIdentifier, "First")], activeIndex: 0))

        #expect(tabBar.items.count == 2)
        #expect(tabBar.items[0] === secondItem)
        #expect(tabBar.items[1] === firstItem)
        #expect(secondItem.title == "Renamed")
        #expect(tabBar.selectedItem === secondItem)
    }

    @Test("A tab that leaves the snapshot leaves the bar")
    func tabLeavingTheSnapshotLosesItsItem() {
        adapter.apply(threeTabs)
        let thirdItem = tabBar.items[2]

        adapter.apply(RuntimeTabBarSnapshot(items: [row(firstTabIdentifier, "First"), row(secondTabIdentifier, "Second")], activeIndex: 0))

        #expect(tabBar.items.map(\.title) == ["First", "Second"])
        #expect(thirdItem.tabBar == nil)
    }

    @Test("A snapshot reports nothing")
    func applyingSnapshotReportsNoSelection() {
        let selected = record { adapter.onSelectTab = $0 }
        let closed = record { adapter.onCloseTab = $0 }

        adapter.apply(threeTabs)
        adapter.apply(RuntimeTabBarSnapshot(items: [row(thirdTabIdentifier, "Third")], activeIndex: 0))

        #expect(selected().isEmpty)
        #expect(closed().isEmpty)
    }

    // MARK: - The user's actions

    @Test("Selecting a tab reports it")
    func userSelectionReportsTheTab() {
        adapter.apply(threeTabs)
        let selected = record { adapter.onSelectTab = $0 }

        tabBar.selectedItem = tabBar.items[2]
        tabBar.delegate?.tabBar?(tabBar, didSelect: tabBar.items[2])

        #expect(selected() == [thirdTabIdentifier])
    }

    @Test("Closing the active tab reports the close, not the tab the bar selects after it")
    func userCloseReportsTheTabAndNotTheNeighbourSelection() async throws {
        adapter.apply(threeTabs)
        let selected = record { adapter.onSelectTab = $0 }
        var closed: [DocumentTabIdentifier] = []
        // The router closes the tab at once, activating the one to its right.
        adapter.onCloseTab = { [adapter, firstTabIdentifier, thirdTabIdentifier] tabIdentifier in
            closed.append(tabIdentifier)
            adapter.apply(RuntimeTabBarSnapshot(items: [
                RuntimeTabBarItem(id: firstTabIdentifier, title: "First", icon: nil),
                RuntimeTabBarItem(id: thirdTabIdentifier, title: "Third", icon: nil),
            ], activeIndex: 1))
        }

        closeAsTheUserDoes(tabBar.items[1])

        #expect(closed == [secondTabIdentifier])
        #expect(selected().isEmpty)
        #expect(tabBar.items.map(\.title) == ["First", "Third"])
        #expect(tabBar.selectedItem === tabBar.items[1])

        // The next selection is the user's again.
        try await settleMainQueue()
        tabBar.selectedItem = tabBar.items[0]
        tabBar.delegate?.tabBar?(tabBar, didSelect: tabBar.items[0])
        #expect(selected() == [firstTabIdentifier])
        #expect(tabBar.items.map(\.title) == ["First", "Third"])
    }

    @Test("A close the router turns down puts the tab back")
    func closeTheRouterTurnsDownPutsTheTabBack() async throws {
        adapter.apply(threeTabs)
        let secondItem = tabBar.items[1]

        closeAsTheUserDoes(secondItem)
        #expect(tabBar.items.count == 2)

        let isBack = await pollUntil(timeout: .seconds(5)) { tabBar.items.count == 3 }
        #expect(isBack, "the tab never came back")
        #expect(tabBar.items[1] === secondItem)
        #expect(tabBar.selectedItem === secondItem)
    }

    @Test("Dragging a tab reports the new order")
    func dragReportsTheNewOrder() {
        adapter.apply(threeTabs)
        let reordered = record { adapter.onReorderTabs = $0 }
        let firstItem = tabBar.items[0]

        tabBar.moveItem(firstItem, to: 2, animated: false)
        tabBar.delegate?.tabBar?(tabBar, didMove: firstItem, from: 0, to: 2)

        #expect(reordered() == [[secondTabIdentifier, thirdTabIdentifier, firstTabIdentifier]])
    }

    // MARK: - Context menu

    @Test("Right-clicking a tab asks for that tab's menu")
    func rightClickAsksTheMenuProviderForThatTab() {
        adapter.apply(threeTabs)
        let menu = NSMenu(title: "Tab")
        var askedTabIdentifiers: [DocumentTabIdentifier] = []
        adapter.menuProvider = { tabIdentifier in
            askedTabIdentifiers.append(tabIdentifier)
            return menu
        }

        let shownMenu = tabBar.delegate?.tabBar?(tabBar, menuFor: tabBar.items[2], event: Self.rightClick) ?? nil

        #expect(shownMenu === menu)
        #expect(askedTabIdentifiers == [thirdTabIdentifier])
    }

    @Test("Right-clicking off the tabs shows no menu")
    func rightClickOffTheTabsShowsNoMenu() {
        adapter.apply(threeTabs)
        var askedTabIdentifiers: [DocumentTabIdentifier] = []
        adapter.menuProvider = { tabIdentifier in
            askedTabIdentifiers.append(tabIdentifier)
            return NSMenu(title: "Tab")
        }

        let shownMenu = tabBar.delegate?.tabBar?(tabBar, menuFor: nil, event: Self.rightClick) ?? nil

        #expect(shownMenu == nil)
        #expect(askedTabIdentifiers.isEmpty)
    }

    // MARK: - Icons

    @Test("An object's tab and an image's tab show their icons")
    func objectAndImageTabsShowTheirIcons() {
        adapter.apply(RuntimeTabBarSnapshot(items: [
            row(firstTabIdentifier, "NSObject", icon: .object(.objc(.type(.class)))),
            row(secondTabIdentifier, "Foundation", icon: .image(.framework)),
        ], activeIndex: 0))

        #expect(tabBar.items[0].image != nil)
        #expect(tabBar.items[0].image?.size == NSSize(width: 16, height: 16))
        #expect(tabBar.items[1].image === RuntimeImageKind.framework.coloredIcon)
    }

    @Test("An empty tab shows no icon")
    func emptyTabShowsNoIcon() {
        adapter.apply(RuntimeTabBarSnapshot(items: [row(firstTabIdentifier, "No Selection")], activeIndex: 0))

        #expect(tabBar.items[0].image == nil)
    }

    @Test("A tab whose icon changes shows the new one")
    func changedIconReplacesTheImage() {
        adapter.apply(RuntimeTabBarSnapshot(items: [row(firstTabIdentifier, "No Selection")], activeIndex: 0))

        adapter.apply(RuntimeTabBarSnapshot(items: [row(firstTabIdentifier, "Foundation", icon: .image(.framework))], activeIndex: 0))

        #expect(tabBar.items[0].image === RuntimeImageKind.framework.coloredIcon)
    }
}
