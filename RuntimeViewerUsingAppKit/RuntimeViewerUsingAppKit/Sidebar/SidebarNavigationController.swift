import AppKit
import AppKitPlus
import RuntimeViewerUI

/// The sidebar's navigation stack.
///
/// Its pages are transparent from macOS 26 on and sit on the split view item's glass. While a push or
/// pop slides one page over the other, AppKitPlus clips the page underneath to the part the sliding
/// page does not cover (`coveredPageClipping`, left at `.automatic`, which turns it on because this
/// controller's view lies inside the sidebar's `NSGlassEffectView`, or its `NSVisualEffectView`
/// before macOS 26), so the sliding page shows the glass itself rather than the other page.
/// Background: `Documentations/ResolvedIssues/2026-09-18-sidebar-transition-backdrop-glass-replica.md`.
final class SidebarNavigationController: BaseNavigationController {}
