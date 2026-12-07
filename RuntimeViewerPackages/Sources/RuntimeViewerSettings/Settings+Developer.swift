import Foundation
import MetaCodable

extension Settings {
    /// Switches for exercising the app itself while developing it.
    ///
    /// Settings › Developer edits them, and that page exists in Debug builds only. They are
    /// persisted like every other setting, and ``isEnabled`` governs all of them at once: while it
    /// is off, no option takes effect, yet each keeps its configured value for the next time it
    /// is turned on. Consumers read the `effective…` properties, which already account for the
    /// switch, rather than checking it themselves.
    @Codable
    @MemberInit
    public struct Developer: Sendable {
        /// The master switch.
        @Default(false)
        public var isEnabled: Bool

        /// How long every interface fetch of the content pane waits before it starts, in seconds,
        /// while ``isEnabled`` is on. Zero turns it off.
        ///
        /// The wait comes ahead of the document's interface cache, so it holds back an object
        /// that is already cached too. That is the point: it brings the content loading plate
        /// up on demand, for any delay longer than its 100-millisecond grace period.
        @Default(0.0)
        public var contentLoadingDelay: TimeInterval

        /// Whether My Mac, My Mac (Mac Catalyst) and the processes attached on this Mac share the
        /// data of the shared cache images — each image indexed, printed and scanned once, by
        /// the engine that owns it — while ``isEnabled`` is on. Turned off, every engine keeps
        /// its own copy, as it did before they shared: for comparing memory, and for telling a
        /// difference in what an engine shows from one that sharing makes.
        @Default(true)
        public var sharesSharedCacheImages: Bool

        /// The onboarding page every launch shows while ``isEnabled`` is on, whatever page the launch
        /// would show otherwise, for exercising how it comes up beside the Welcome window. Continuing
        /// from it records nothing, so the pages a launch shows by themselves are left as they were.
        @Default(OnboardingPageAtEveryLaunch.off)
        public var onboardingPageAtEveryLaunch: OnboardingPageAtEveryLaunch

        public static let `default` = Self()

        /// The content loading delay that actually applies: ``contentLoadingDelay`` while the
        /// master switch is on, zero otherwise.
        public var effectiveContentLoadingDelay: TimeInterval {
            isEnabled ? contentLoadingDelay : 0
        }

        /// Whether the engines share the shared cache images: ``sharesSharedCacheImages`` while
        /// the master switch is on, and the default — sharing — otherwise.
        public var effectiveSharesSharedCacheImages: Bool {
            isEnabled ? sharesSharedCacheImages : true
        }

        /// The onboarding page every launch shows: ``onboardingPageAtEveryLaunch`` while the master
        /// switch is on, ``OnboardingPageAtEveryLaunch/off`` otherwise.
        public var effectiveOnboardingPageAtEveryLaunch: OnboardingPageAtEveryLaunch {
            isEnabled ? onboardingPageAtEveryLaunch : .off
        }
    }
}

extension Settings.Developer {
    /// Which onboarding page ``onboardingPageAtEveryLaunch`` shows.
    public enum OnboardingPageAtEveryLaunch: String, Codable, CaseIterable, Sendable {
        /// None: a launch shows the page it would show anyway, if any.
        case off
        /// The page someone sees on their first launch.
        case welcome
        /// The What's New Help › What's New in RuntimeViewer shows: the running release's page, or the
        /// latest one before it.
        case whatsNew
    }
}
