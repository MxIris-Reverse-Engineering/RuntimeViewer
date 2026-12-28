#if os(iOS) || os(visionOS)

import UIKit

/// The filter field of a sidebar navigator — the objects', Find's results' and the Report's — the
/// counterpart of the filter field at the bottom of each Mac navigator: a compact search field that
/// says Filter and shows the filter symbol in place of the magnifying glass, so it does not pass for
/// Find's query field above it. Every navigator uses this one, so they look alike.
public final class NavigatorFilterField: UISearchTextField {
    public override init(frame: CGRect) {
        super.init(frame: frame)
        placeholder = "Filter"
        autocapitalizationType = .none
        autocorrectionType = .no
        smartQuotesType = .no
        smartDashesType = .no
        returnKeyType = .done
        let filterImageView = UIImageView(image: UIImage(systemName: "line.3.horizontal.decrease.circle"))
        filterImageView.tintColor = .secondaryLabel
        filterImageView.contentMode = .scaleAspectFit
        leftView = filterImageView
        leftViewMode = .always
        // The filter applies as the user types; Return only puts the keyboard away. A field with an
        // action for this event resigns on Return by itself.
        addAction(UIAction { _ in }, for: .editingDidEndOnExit)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

#endif
