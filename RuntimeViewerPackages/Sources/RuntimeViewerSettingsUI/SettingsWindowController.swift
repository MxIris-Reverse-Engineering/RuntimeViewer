#if os(macOS)

import Dependencies
import DependenciesMacros
import RuntimeViewerSettings
import UIFoundationSettingsUI

package final class SettingsWindowController: UIFoundationSettingsUI.SettingsWindowController {
    fileprivate static let shared = SettingsWindowController()

    private init() {
        super.init(configuration: SettingsConfiguration(sidebarIconSize: 15), pages: Self.pages)
    }

    /// The sidebar's entries, in order. Each names its glyph's colour: one without takes the sidebar's own, the accent
    /// colour, from UIFoundation 0.55.0 on.
    @SettingsPageBuilder
    static func pages() -> [SettingsPage] {
        SettingsPage("General", id: "general", plainSymbol: "gearshape", tint: .primary) {
            GeneralSettingsView()
        }
        SettingsPage("Editor", id: "editor", plainSymbol: "text.alignleft", tint: .primary) {
            EditorSettingsView()
        }
        SettingsPage("Theme", id: "theme", plainSymbol: "paintpalette", tint: .primary) {
            ThemeSettingsView()
        }
        SettingsPage("Generation Options", id: RuntimeViewerSettings.Settings.PageIdentifier.generationOptions.rawValue, plainSymbol: "ellipsis.curlybraces", tint: .primary) {
            GenerationOptionsSettingsView()
        }
        SettingsPage("Filter Scope", id: RuntimeViewerSettings.Settings.PageIdentifier.filterScope.rawValue, plainSymbol: "slider.horizontal.3", tint: .primary) {
            FilterScopeSettingsView()
        }
        SettingsPage("Notifications", id: "notifications", plainSymbol: "bell.badge", tint: .primary) {
            NotificationSettingsView()
        }
        SettingsPage("Transformer", id: "transformer", plainSymbol: "arrow.triangle.2.circlepath", tint: .primary) {
            TransformerSettingsView()
        }
        SettingsPage("Indexing", id: "indexing", plainSymbol: "square.stack.3d.down.right", tint: .primary) {
            IndexingSettingsView()
        }
        SettingsPage("Search", id: "search", plainSymbol: "magnifyingglass", tint: .primary) {
            SearchSettingsView()
        }
        SettingsPage("Files", id: "file", plainSymbol: "doc.viewfinder", tint: .primary) {
            FileSettingsView()
        }
        SettingsPage("MCP", id: "mcp", plainSymbol: "network", tint: .primary) {
            MCPSettingsView()
        }
        SettingsPage("Updates", id: "updates", plainSymbol: "arrow.down.circle", tint: .primary) {
            UpdateSettingsView()
        }
        SettingsPage("Helper", id: "helper", plainSymbol: "wrench.and.screwdriver", tint: .primary) {
            HelperServiceSettingsView()
        }
        #if DEBUG
        SettingsPage("Developer", id: "developer", plainSymbol: "hammer", tint: .primary) {
            DeveloperSettingsView()
        }
        #endif
    }

    /// Shows the window on `page`, whichever page it was on.
    package func show(_ page: RuntimeViewerSettings.Settings.PageIdentifier) {
        navigator.navigate(to: page.rawValue)
        showWindow(nil)
    }
}

extension DependencyValues {
    @DependencyEntry(liveValue: MainActor.assumeIsolated { SettingsWindowController.shared })
    package var settingsWindowController: SettingsWindowController
}

#endif
