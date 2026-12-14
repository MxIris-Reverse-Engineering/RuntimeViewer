#if os(iOS) || os(visionOS)

import UIKit
import RuntimeViewerAppCore

/// The menus of the iOS family's Find page (proposal `ios-sidebar-navigators`): one pull-down per
/// component of the mode path, the scope button's, the member kind's and the query field's recent
/// queries — what the Mac's `FindModePathControlAdapter`, scope button and `FindQueryFieldMenuAdapter`
/// show in AppKit's controls. Each item hands its choice to `handler`, which the page feeds to
/// `FindViewModel`'s input.
public enum FindMenus {
    /// The choices a component of the mode path offers, the one it shows checked, separators where the
    /// choices say so; `nil` for a component that offers none (`Find`).
    public static func menu(for component: FindModePathComponent, handler: @escaping (FindModePathChoice) -> Void) -> UIMenu? {
        guard !component.menuChoices.isEmpty else { return nil }
        var groups: [[UIMenuElement]] = [[]]
        for choice in component.menuChoices {
            if choice.isPrecededBySeparator, !(groups.last?.isEmpty ?? true) {
                groups.append([])
            }
            let action = UIAction(title: choice.title) { _ in handler(choice) }
            action.state = choice == component.choice ? .on : .off
            groups[groups.count - 1].append(action)
        }
        return UIMenu(children: groups.map { UIMenu(options: .displayInline, children: $0) })
    }

    /// The scope button's menu, items as the view model lists them: checked, dimmed and grouped.
    public static func menu(for scopeMenuItems: [FindScopeMenuItem], handler: @escaping (FindScopeMenuChoice) -> Void) -> UIMenu {
        var groups: [[UIMenuElement]] = [[]]
        for item in scopeMenuItems {
            if item.isPrecededBySeparator, !(groups.last?.isEmpty ?? true) {
                groups.append([])
            }
            let action = UIAction(title: item.title, attributes: item.isEnabled ? [] : .disabled) { _ in handler(item.choice) }
            action.state = item.isChecked ? .on : .off
            groups[groups.count - 1].append(action)
        }
        return UIMenu(children: groups.map { UIMenu(options: .displayInline, children: $0) })
    }

    /// The member kinds a Members search narrows to, the one in use checked.
    public static func menu(forMemberKindFilter selectedFilter: FindMemberKindFilter, handler: @escaping (FindMemberKindFilter) -> Void) -> UIMenu {
        UIMenu(children: FindMemberKindFilter.allCases.map { filter in
            let action = UIAction(title: filter.title) { _ in handler(filter) }
            action.state = filter == selectedFilter ? .on : .off
            return action
        })
    }

    /// The query field's recent queries, most recent first, each run again as it was when chosen, and
    /// Clear Recents; `No Recent Searches`, dimmed, while there are none.
    public static func recentQueriesMenu(
        for recentQueries: [FindQuery],
        querySelected: @escaping (FindQuery) -> Void,
        clearSelected: @escaping () -> Void
    ) -> UIMenu {
        guard !recentQueries.isEmpty else {
            return UIMenu(children: [UIAction(title: "No Recent Searches", attributes: .disabled) { _ in }])
        }
        let queryActions = recentQueries.map { query in
            UIAction(title: recentQueryTitle(for: query)) { _ in querySelected(query) }
        }
        return UIMenu(title: "Recent Searches", children: [
            UIMenu(options: .displayInline, children: queryActions),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Clear Recents", attributes: .destructive) { _ in clearSelected() },
            ]),
        ])
    }

    /// A recent query's title, as the Mac's menu words it: its scope, how it searches and its term, a
    /// pattern by its token title in angle quotes, since a UIKit menu item shows no tokens.
    static func recentQueryTitle(for query: FindQuery) -> String {
        FindRecentQueries.titlePrefix(for: query) + displayText(of: query.term) + FindRecentQueries.titleSuffix(for: query)
    }

    /// A term as text, each pattern written as its token title in angle quotes.
    public static func displayText(of term: FindQueryTerm) -> String {
        term.components.reduce(into: "") { displayText, component in
            switch component {
            case .text(let text):
                displayText += text
            case .pattern(let pattern):
                displayText += "‹\(pattern.tokenTitle)›"
            }
        }
    }
}

#endif
