import Foundation
import RuntimeViewerArchitectures
import RuntimeViewerSettings

extension SettingsAccess {
    /// The Filter Scope settings now and whenever they change — the global scope or any image's
    /// override. Emits on the main thread.
    public nonisolated func filterScopeSettingsObservable() -> Observable<Settings.FilterScopeSettings> {
        Observable<Settings.FilterScopeSettings>.tracking { [self] in
            MainActor.assumeIsolated {
                self.filterScope
            }
        }
    }
}
