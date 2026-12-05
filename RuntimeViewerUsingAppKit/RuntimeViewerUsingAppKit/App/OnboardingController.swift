import AppKit
import FoundationToolbox
import OSLog
import RuntimeViewerApplication
import RuntimeViewerSettings
import Dependencies
import DependenciesMacros

/// Shows the onboarding pages: the welcome page on someone's first launch, What's New on the first
/// launch of a new feature release, and What's New again from Help › What's New in RuntimeViewer
/// (proposal `onboarding-pages`).
///
/// RuntimeViewerAppCore's `OnboardingPolicy` decides which page a launch shows, once the settings are
/// read; RuntimeViewerAppUI draws it with OnBoardingKit, as tall as its content so that nothing on it
/// scrolls. On a document window the page is a sheet; otherwise it shows in a window of its own.
///
/// **The Welcome window waits for the page.** At launch the page waits for the first of two things: a
/// document window becoming main, which takes the page as a sheet, or the Welcome window being about to
/// show — `WelcomeController` asks ``holdsBackWelcomeWindow(until:)`` first — which brings the page up in
/// a window of its own and the Welcome window only after Continue. While any page is in a window of its
/// own, the Welcome window waits for it the same way.
///
/// Continue records the page's release (`AppDefaults.lastPresentedOnboardingRelease`), so the page shows
/// once; quitting with the page still up shows it again on the next launch. The Help menu's page records
/// nothing, and neither does the page Settings › Developer › Show at Every Launch has every launch show
/// in place of the one the policy picks, the same way, so that how it comes up can be tried again and again.
///
/// Following the `AppDelegate` convention, `AppDelegate` only forwards to the methods below.
@Loggable
@MainActor
final class OnboardingController {
    fileprivate static let shared = OnboardingController()

    @Dependency(\.appDefaults) private var appDefaults
    @Dependency(\.settings) private var settings
    @Dependency(\.settingsLifecycleController) private var settingsLifecycleController

    private let catalog = OnboardingCatalog.runtimeViewer

    /// Whether the launch's page has been decided; it is decided once.
    private var hasDecidedLaunchPage = false

    /// The launch's page, while it waits for a window to show on, with what its Continue records.
    private var pendingLaunchPage: (page: OnboardingPage, release: FeatureRelease?)?

    private var documentWindowObservation: (any NSObjectProtocol)?

    /// The page on screen. The sheet or the window showing it keeps it alive; it goes back to `nil` when
    /// the page is continued.
    private weak var presentedContainer: NSViewController?

    /// The window of a page shown in a window of its own, kept until the next one replaces it.
    private var standaloneWindow: NSWindow?

    /// What waits for the page in a window of its own to be continued: the Welcome window.
    private var actionsAfterStandalonePage: [@MainActor () -> Void] = []

    private init() {}

    /// The feature release of the running app, from its marketing version.
    private var currentRelease: FeatureRelease? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap(FeatureRelease.init(marketingVersion:))
    }

    // MARK: - Lifecycle

    /// Called from `applicationDidFinishLaunching(_:)`.
    func start() {
        Task { [weak self] in
            guard let self else { return }
            await settingsLifecycleController.waitUntilLoaded()
            decideLaunchPage()
        }
    }

    /// Help › What's New in RuntimeViewer: the running release's page, or the latest one before it. On
    /// the main window when it is a document window, in a window of its own otherwise.
    func showWhatsNew() {
        guard let currentRelease, let page = catalog.latestWhatsNewPage(upTo: currentRelease) else {
            #log(.info, "No What's New page up to the running release")
            return
        }
        let documentWindow = NSApp.mainWindow.flatMap { isDocumentWindow($0) ? $0 : nil }
        present(page, onSheetOf: documentWindow, recording: nil)
    }

    /// Called by `WelcomeController` before the Welcome window shows. The launch's page, if it is still
    /// waiting for a window, comes up in a window of its own now; while a page is in a window of its own,
    /// the Welcome window waits until it is continued.
    ///
    /// - Parameter showWelcomeWindow: Called once the page is continued, when this returns `true`.
    /// - Returns: `true` when the Welcome window has to wait for the page.
    func holdsBackWelcomeWindow(until showWelcomeWindow: @escaping @MainActor () -> Void) -> Bool {
        // AppKit asks for the untitled document — the Welcome window at launch — once the settings are
        // read at the earliest, and may ask before the launch task below has decided.
        if settingsLifecycleController.isLoaded {
            decideLaunchPage()
        }
        if let pendingLaunchPage {
            stopWaitingForWindow()
            present(pendingLaunchPage.page, onSheetOf: nil, recording: pendingLaunchPage.release)
        }
        guard isShowingStandalonePage else { return false }
        actionsAfterStandalonePage.append(showWelcomeWindow)
        return true
    }

    // MARK: - Launch

    private func decideLaunchPage() {
        guard !hasDecidedLaunchPage else { return }
        hasDecidedLaunchPage = true
        guard let currentRelease else {
            #log(.error, "The marketing version names no feature release; no onboarding page")
            return
        }
        let page: OnboardingPage
        let release: FeatureRelease?
        if let pageForEveryLaunch = OnboardingPolicy.pageForEveryLaunch(
            settings.developer.effectiveOnboardingPageAtEveryLaunch,
            currentRelease: currentRelease,
            catalog: catalog
        ) {
            // Settings › Developer asks for it: shown as the launch's own page would be, recording nothing.
            page = pageForEveryLaunch
            release = nil
        } else if let pageForLaunch = OnboardingPolicy.pageForLaunch(
            currentRelease: currentRelease,
            lastPresentedRelease: appDefaults.lastPresentedOnboardingRelease,
            hasStoredSettings: settings.didFindStoredSettingsOnLoad,
            catalog: catalog
        ) {
            page = pageForLaunch
            release = currentRelease
        } else {
            return
        }

        if let mainWindow = NSApp.mainWindow, isDocumentWindow(mainWindow) {
            present(page, onSheetOf: mainWindow, recording: release)
        } else {
            waitForWindow(toPresent: page, recording: release)
        }
    }

    /// Shows the page on the first document window to become main, unless the Welcome window asks first
    /// (``holdsBackWelcomeWindow(until:)``).
    private func waitForWindow(toPresent page: OnboardingPage, recording release: FeatureRelease?) {
        pendingLaunchPage = (page, release)
        documentWindowObservation = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window, self.isDocumentWindow(window), let pendingLaunchPage = self.pendingLaunchPage else { return }
                self.stopWaitingForWindow()
                self.present(pendingLaunchPage.page, onSheetOf: window, recording: pendingLaunchPage.release)
            }
        }
    }

    private func stopWaitingForWindow() {
        pendingLaunchPage = nil
        if let documentWindowObservation {
            NotificationCenter.default.removeObserver(documentWindowObservation)
        }
        documentWindowObservation = nil
    }

    // MARK: - Presenting

    private func isDocumentWindow(_ window: NSWindow) -> Bool {
        window.windowController?.document != nil
    }

    private var isShowingStandalonePage: Bool {
        guard let standaloneWindow, standaloneWindow.isVisible else { return false }
        return presentedContainer?.viewIfLoaded?.window === standaloneWindow
    }

    /// Shows the page as a sheet of `documentWindow`, or in a window of its own when that is `nil` or
    /// already has a sheet. Does nothing while a page is on screen.
    ///
    /// - Parameter release: What Continue records, or `nil` to record nothing.
    private func present(_ page: OnboardingPage, onSheetOf documentWindow: NSWindow?, recording release: FeatureRelease?) {
        guard presentedContainer?.viewIfLoaded?.window?.isVisible != true else { return }
        let sheetParent = documentWindow.flatMap { window in
            window.attachedSheet == nil && window.contentViewController != nil ? window : nil
        }
        let onContinue: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            pageDidContinue(recording: release)
        }

        if let sheetParent {
            presentedContainer = page.presentAsSheet(on: sheetParent, onContinue: onContinue)
        } else if let window = page.makeWindow(onContinue: onContinue) {
            presentedContainer = window.contentViewController
            window.center()
            window.makeKeyAndOrderFront(nil)
            standaloneWindow = window
        }
        if presentedContainer == nil {
            #log(.info, "OnBoardingKit is not on this system; no onboarding page")
        }
    }

    /// Continue, called while the page is still on screen: it leaves right after this returns, so a window
    /// that waited for it comes up first and the app is never without a window.
    private func pageDidContinue(recording release: FeatureRelease?) {
        if let release {
            appDefaults.lastPresentedOnboardingRelease = release
        }
        presentedContainer = nil
        let actions = actionsAfterStandalonePage
        actionsAfterStandalonePage.removeAll()
        for action in actions {
            action()
        }
    }
}

// MARK: - Dependencies

extension DependencyValues {
    @DependencyEntry(liveValue: MainActor.assumeIsolated { OnboardingController.shared })
    var onboardingController: OnboardingController
}
