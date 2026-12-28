#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKitPlus
import Foundation
import IDEKit
import RuntimeViewerAppCore
import RuntimeViewerArchitectures

/// The pages that keep one list of recent filters between them. The raw values are the keys the lists are
/// saved under in `AppDefaults.navigatorFilterFieldStates`; never change one.
public enum NavigatorRecentFiltersGroup: String, CaseIterable, Sendable {
    /// The image list's Directory and Bookmarks pages.
    case imageList
    /// The object list's List and Bookmarks pages.
    case runtimeObjectList
    /// The filter under the Find navigator's results.
    case findResults
    /// The Report navigator.
    case report
}

/// Keeps the filter fields' recent filters where every version of the app has kept them,
/// `AppDefaults.navigatorFilterFieldStates`, for IDEKit's `NavigatorTextFilterFieldAdapter`.
@MainActor
final class AppDefaultsFilterFieldStateStore: FilterFieldStateStoring {
    @Dependency(\.appDefaults)
    private var appDefaults

    func filterFieldState(forGroup groupIdentifier: String) -> Data? {
        appDefaults.navigatorFilterFieldStates[groupIdentifier]
    }

    func setFilterFieldState(_ state: Data?, forGroup groupIdentifier: String) {
        appDefaults.navigatorFilterFieldStates[groupIdentifier] = state
    }

    /// Reports every change of the lists, whichever group's it is: the adapter compares its own group's
    /// list with the one it knows before it takes it up.
    func observeExternalStateChanges(
        forGroup groupIdentifier: String,
        handler: @escaping @MainActor () -> Void
    ) -> FilterFieldStateObservation {
        let subscription = appDefaults.$navigatorFilterFieldStates
            .asSignal(onErrorSignalWith: .empty())
            .emitOnNextMainActor { _ in
                handler()
            }
        return FilterFieldStateObservation {
            subscription.dispose()
        }
    }
}

extension NavigatorTextFilterFieldAdapter {
    /// Makes `filterField` the filter field of a sidebar page whose recent filters are `recentFiltersGroup`'s.
    /// A field that filters code rather than names passes `false` for `endsTokensAtCommas`: code is full of
    /// commas.
    public convenience init(
        filterField: NSFilterTokenField,
        recentFiltersGroup: NavigatorRecentFiltersGroup,
        endsTokensAtCommas: Bool = true
    ) {
        self.init(
            filterField: filterField,
            recentFiltersGroupIdentifier: recentFiltersGroup.rawValue,
            stateStore: AppDefaultsFilterFieldStateStore(),
            endsTokensAtCommas: endsTokensAtCommas
        )
    }
}

#endif
