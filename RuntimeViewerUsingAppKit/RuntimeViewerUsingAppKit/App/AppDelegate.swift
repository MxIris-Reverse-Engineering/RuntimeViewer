import AppKit
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication
import RuntimeViewerCommunication
import RuntimeViewerInjection
import RuntimeViewerCrossReferences
import RuntimeViewerMCPBridge
import RuntimeViewerSimulatorInstaller

@MainActor
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    fileprivate static let shared = AppDelegate()

    @Dependency(\.appRouter) private var appRouter
    @Dependency(\.appearanceController) private var appearanceController
    @Dependency(\.commandLineHostController) private var commandLineHostController
    @Dependency(\.debugMenuController) private var debugMenuController
    @Dependency(\.helperServiceVersionChecker) private var helperServiceVersionChecker
    @Dependency(\.mcpService) private var mcpService
    @Dependency(\.onboardingController) private var onboardingController
    @Dependency(\.fileController) private var fileController
    @Dependency(\.frameworkInstanceController) private var frameworkInstanceController
    @Dependency(\.runtimeConnectionNotificationService) private var runtimeConnectionNotificationService
    @Dependency(\.runtimeDerivedDataController) private var runtimeDerivedDataController
    @Dependency(\.settingsLifecycleController) private var settingsLifecycleController
    @Dependency(\.sourceEditorBridgeProvider) private var sourceEditorBridgeProvider
    @Dependency(\.tabMenuController) private var tabMenuController
    @Dependency(\.updaterService) private var updaterService
    @Dependency(\.welcomeController) private var welcomeController
    @Dependency(\.simulatorInstallerWindowController) private var simulatorInstallerWindowController
    @Dependency(\.windowLifecycleController) private var windowLifecycleController

    private override init() {
        super.init()
    }
    
    
    static func main() {
        // Has to run before AppKit does anything, not from a lifecycle callback. Window restoration
        // is driven by the open-application Apple Event inside `NSApplication.run()`, which lands
        // *before* `applicationDidFinishLaunching`: the restored document window builds its
        // coordinator, which resolves `RuntimeEngineManager` and through it `HelperServiceManager`,
        // whose installer stores the `SMAppService` built from `RuntimeViewerMachServiceName`.
        // Selecting the variant afterwards left that installer pinned to the non-arm64e daemon, so
        // installing the helper failed with "Unable to read plist" while every status read, being
        // recomputed, looked correct. See
        // Documentations/ResolvedIssues/2026-09-18-arm64e-variant-selected-after-window-restoration.md.
        #if RUNTIMEVIEWER_ARM64E
        runtimeViewerIsARM64EVariant = true
        #endif

        // Takes AppKit's AutoFill submenu, which offers to type a password into a
        // class dump, out of the menus. Before `mainMenu` is assigned: AppKit
        // reads the default this registers once, as it customizes the main menu,
        // and caches the answer for the process, so from a lifecycle callback the
        // call has no effect and nothing says so.
        SystemAutoFillMenuSuppression.install()

        // Before `NSApplication.run()`: the first document controller made
        // becomes the shared one, and window restoration inside `run()` would
        // make a plain one. This one opens Mach-O files, bundles and dyld
        // shared caches in file mode.
        DocumentController.install()

        // Puts the injection commands into the engine command table. Has to
        // happen before any engine connects, because handlers are installed as
        // a connection is set up — and window restoration inside
        // `NSApplication.run()` builds engines. Every process that serves an
        // engine makes this call; forgetting it is not a compile error, it just
        // makes this process look to a host like a build without those
        // commands. The Mac's own injection goes through the privileged helper
        // daemon rather than a `RuntimeInjectionService`, so there is no
        // service to hand over here.
        RuntimeInjection.install()
        // The cross-reference commands, by the same rule and for the same
        // reason.
        RuntimeCrossReferences.install()

        let application = autoreleasepool {
            @Dependency(\.mainMenuController) var mainMenuController

            let application = NSApplication.shared
            application.delegate = AppDelegate.shared
            application.setActivationPolicy(.regular)
            application.mainMenu = mainMenuController.makeMainMenu()
            return application
        }
        application.run()
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        NSToolbarItemViewerOverflowFix.install()
        CustomToolTipManager.install()

        settingsLifecycleController.loadOnLaunch()
        welcomeController.start()
        onboardingController.start()
        runtimeConnectionNotificationService.start()
        sourceEditorBridgeProvider.startPrewarming()
        appearanceController.start()
        debugMenuController.install()
        tabMenuController.install()
        mcpService.start(for: AppMCPBridgeDocumentProvider())
        commandLineHostController.start()
        updaterService.start()
        runtimeDerivedDataController.install()
        fileController.start()
        frameworkInstanceController.start()
        helperServiceVersionChecker.checkOnLaunch()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        settingsLifecycleController.shouldTerminate(sender)
    }

    func applicationWillTerminate(_ notification: Notification) {
        updaterService.stop()
        commandLineHostController.stop()
        mcpService.stop()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        windowLifecycleController.shouldTerminateAfterLastWindowClosed
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        windowLifecycleController.handleReopen(for: sender)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        welcomeController.shouldOpenUntitledDocument()
    }

    @objc func showSettings(_ sender: Any?) {
        appRouter.trigger(.settings)
    }

    @objc func showWelcomeWindow(_ sender: Any?) {
        welcomeController.showWindow()
    }

    @objc func showWhatsNew(_ sender: Any?) {
        onboardingController.showWhatsNew()
    }

    @objc func showSimulatorInstaller(_ sender: Any?) {
        simulatorInstallerWindowController.showWindow(nil)
    }

    @objc func deleteDerivedData(_ sender: Any?) {
        runtimeDerivedDataController.confirmAndDeleteAll()
    }
}
