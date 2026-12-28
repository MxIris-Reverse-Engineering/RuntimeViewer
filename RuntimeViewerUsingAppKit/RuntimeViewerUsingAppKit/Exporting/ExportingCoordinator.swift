import AppKit
import FoundationToolbox
import RuntimeViewerApplication
import RuntimeViewerArchitectures

typealias ExportingTransition = Transition<ExportingWindowController>

@Loggable(.private)
final class ExportingCoordinator: SceneCoordinator<ExportingRoute, ExportingTransition> {
    let exportingState: ExportingState

    let documentState: DocumentState

    /// The content of the window, which the steps are performed on.
    private lazy var exportingViewController = ExportingViewController(router: self)

    init?(documentState: DocumentState) {
        guard let currentImageNode = documentState.currentImageNode
        else { return nil }
        self.exportingState = .init(imagePath: currentImageNode.path, imageName: currentImageNode.name)
        self.documentState = documentState
        super.init(windowController: .init(), initialRoute: nil)
        windowController.contentViewController = exportingViewController
        trigger(.initial)
    }

    override func prepareTransition(for route: ExportingRoute) -> ExportingTransition {
        switch route {
        case .initial:
            let configurationViewController = ExportingConfigurationViewController()
            let configurationViewModel = ExportingConfigurationViewModel(exportingState: exportingState, documentState: documentState, router: self)
            configurationViewController.setupBindings(for: configurationViewModel)

            let progressViewController = ExportingProgressViewController()
            let progressViewModel = ExportingProgressViewModel(exportingState: exportingState, documentState: documentState, router: self)
            progressViewController.setupBindings(for: progressViewModel)

            let completionViewController = ExportingCompletionViewController()
            let completionViewModel = ExportingCompletionViewModel(exportingState: exportingState, documentState: documentState, router: self)
            completionViewController.setupBindings(for: completionViewModel)

            return .multiple(
                .perform(.set([configurationViewController, progressViewController, completionViewController]), on: exportingViewController),
                .perform(.select(index: 0), on: exportingViewController)
            )
        case .previous:
            switch exportingState.currentStep {
            case .configuration:
                break
            case .progress:
                exportingState.destinationURL = nil
                exportingState.currentStep = .configuration
            case .completion:
                break
            }
            return .perform(.select(index: exportingState.currentStep.rawValue), on: exportingViewController)
        case .next:
            switch exportingState.currentStep {
            case .configuration:
                if exportingState.destinationURL == nil {
                    trigger(.directoryPicker)
                    return .none()
                } else {
                    exportingState.currentStep = .progress
                }
            case .progress:
                exportingState.currentStep = .completion
            case .completion:
                removeFromParent()
                return .endSheetOnTop()
            }
            return .perform(.select(index: exportingState.currentStep.rawValue), on: exportingViewController)
        case .cancel:
            removeFromParent()
            return .endSheetOnTop()
        case .directoryPicker:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.directory]
            panel.canCreateDirectories = true
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.beginSheetModal(for: rootWindowController.contentWindow) { [weak self, weak panel] result in
                guard result == .OK, let self, let panel, let url = panel.url else { return }
                exportingState.destinationURL = url
                trigger(.next)
            }
            return .none()
        }
    }
}
