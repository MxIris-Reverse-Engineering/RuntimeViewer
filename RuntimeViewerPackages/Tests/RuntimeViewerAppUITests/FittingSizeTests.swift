import AppKit
import Testing
import RuntimeViewerUI

/// Regression suite for the Filter Scope popover that opened with empty room around its last row: it was as tall as if the
/// rows it had hidden were still there.
///
/// The fixture is a view controller sized as the popovers are — `preferredContentSize` set once with every row showing,
/// then again whenever a row comes or goes. AppKit's own constraints of the size set first hold the controller's view from
/// then on, so measuring that view never gives a smaller size.
@Suite("Fitting size of a view controller's content")
@MainActor
struct FittingSizeTests {
    @Test("the preferred size shrinks when a row is hidden and grows back when it returns")
    func preferredContentSizeFollowsTheRowsShowing() {
        let viewController = RowsViewController()
        viewController.loadViewIfNeeded()
        let sizeOfEveryRow = viewController.preferredContentSize
        #expect(sizeOfEveryRow == RowsViewController.size(showingRows: 3))

        viewController.setLastRowHidden(true)
        #expect(viewController.preferredContentSize == RowsViewController.size(showingRows: 2))

        viewController.setLastRowHidden(false)
        #expect(viewController.preferredContentSize == sizeOfEveryRow)
    }
}

private final class RowsViewController: NSViewController {
    private static let rowSize = NSSize(width: 100, height: 20)
    private static let spacing: CGFloat = 6
    private static let insets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 10)

    private let rows = (0 ..< 3).map { _ in NSView() }
    private lazy var contentStack = NSStackView(views: rows)

    static func size(showingRows rowCount: Int) -> NSSize {
        let rowsHeight = CGFloat(rowCount) * rowSize.height
        let spacingHeight = CGFloat(rowCount - 1) * spacing
        return NSSize(
            width: rowSize.width + insets.left + insets.right,
            height: rowsHeight + spacingHeight + insets.top + insets.bottom
        )
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = Self.spacing
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentStack)

        var constraints = [
            contentStack.topAnchor.constraint(equalTo: view.topAnchor, constant: Self.insets.top),
            contentStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.insets.left),
            contentStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.insets.right),
            contentStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Self.insets.bottom),
        ]
        for row in rows {
            constraints.append(row.widthAnchor.constraint(equalToConstant: Self.rowSize.width))
            constraints.append(row.heightAnchor.constraint(equalToConstant: Self.rowSize.height))
        }
        NSLayoutConstraint.activate(constraints)

        updatePreferredContentSize()
    }

    func setLastRowHidden(_ isHidden: Bool) {
        rows.last?.isHidden = isHidden
        updatePreferredContentSize()
    }

    private func updatePreferredContentSize() {
        preferredContentSize = contentStack.box.fittingSize(insetBy: Self.insets)
    }
}
