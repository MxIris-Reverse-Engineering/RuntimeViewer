#if canImport(UIKit)

import UIKit
import RuntimeViewerUI
import RuntimeViewerApplication
import RuntimeViewerArchitectures

/// The page of a step with nothing to show yet: an empty tab, and for now an image's step, whose
/// page comes with the jump bar.
class ContentPlaceholderViewController: UIKitViewController<ContentPlaceholderViewModel>, ContentNavigationStackPage {
    let placeholerLabel = UILabel()

    let navigationStackStep: RuntimeNavigationStackStep

    var paneBarButtonItems: [UIBarButtonItem] = []

    init(navigationStackStep: RuntimeNavigationStackStep) {
        self.navigationStackStep = navigationStackStep
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        placeBarButtonItems()

        if #available(iOS 17.0, tvOS 17.0, *) {
            var contentUnavailableConfiguration = UIContentUnavailableConfiguration.empty()
            contentUnavailableConfiguration.text = "Select a runtime object"
            contentUnavailableConfiguration.textProperties.font = .systemFont(ofSize: 25, weight: .regular)
            contentUnavailableConfiguration.textProperties.color = .secondaryLabel
            self.contentUnavailableConfiguration = contentUnavailableConfiguration
        } else {
            hierarchy {
                placeholerLabel
            }

            placeholerLabel.snp.makeConstraints { make in
                make.center.equalToSuperview()
            }

            placeholerLabel.do {
                $0.text = "Select a runtime object"
                $0.font = .systemFont(ofSize: 25, weight: .regular)
                $0.textColor = .secondaryLabel
            }
        }
    }
}

#endif
