
import Foundation
import RuntimeViewerCore
import RuntimeViewerArchitectures

/// One row of an empty editor pane's start page: a recent image or object, or a match of the page's
/// Open Quickly field — an object, or an image by name (proposal `editor-start-page`) — and of
/// File › Open Quickly…'s bar. Xcode's initial editor draws a recent file's row with the item's icon
/// and name, and under them its path, the first component's icon and every component's name; its
/// Open Quickly list draws a match the same way, larger, with what the query matched in the name
/// highlighted (`titleText`).
///
/// A row never changes once made, so it carries its appearance as a plain value.
public final class ContentStartPageItemCellViewModel: NSObject, @unchecked Sendable {
    /// What the row opens.
    public enum Item: Hashable, Sendable {
        /// An object, shown in its own language.
        case object(RuntimeObject)
        /// An image, by the path its image tree node gives (`RuntimeImageNode.path`): its image page.
        case image(path: String)
    }

    public struct Appearance: Hashable, Sendable {
        public var icon: IconDescriptor
        /// The colour the template `icon` is drawn in: an image's kind's (`ColorDescriptor.imageKind(_:)`),
        /// as Xcode tints a file's symbol. `nil` for an object's glyph, which carries its own colours.
        public var iconColor: ColorDescriptor?
        public var title: String
        /// Where an Open Quickly query matched `title`, as UTF-16 ranges; empty for a recent item.
        public var titleMatchedRanges: [NSRange]
        /// The icon in front of the path: the first component's.
        public var pathIcon: IconDescriptor?
        /// The path's components, joined with chevrons when drawn.
        public var pathComponents: [String]

        public init(icon: IconDescriptor, iconColor: ColorDescriptor?, title: String, titleMatchedRanges: [NSRange] = [], pathIcon: IconDescriptor?, pathComponents: [String]) {
            self.icon = icon
            self.iconColor = iconColor
            self.title = title
            self.titleMatchedRanges = titleMatchedRanges
            self.pathIcon = pathIcon
            self.pathComponents = pathComponents
        }

        /// The title as the row draws it. A match of Open Quickly shows what the query matched as
        /// `.emphasized` and the rest as `.secondary`, as Xcode's Open Quickly list highlights a match
        /// (`IDEOpenQuicklyFilterMatchFormatter`); a recent item's name is `.primary` throughout.
        public var titleText: RowText {
            guard !titleMatchedRanges.isEmpty else { return RowText(title) }
            return RowText(title, role: .secondary).marking(titleMatchedRanges, as: .emphasized)
        }
    }

    public let item: Item

    public let appearance: Appearance

    public init(item: Item, appearance: Appearance) {
        self.item = item
        self.appearance = appearance
    }

    /// A row for `item` on an engine named `engineName` (`RuntimeEngine.source.description`) whose
    /// icon is found again by `engineID`: an object under its image, an image under the folder
    /// holding it (`containingFolderName(ofImageAt:)`). A match of Open Quickly passes where the
    /// query matched the item's name, its display name or its image's name.
    public convenience init(item: Item, engineName: String, engineID: String, titleMatchedRanges: [NSRange] = []) {
        let appearance: Appearance
        switch item {
        case .object(let object):
            appearance = Appearance(
                icon: .runtimeObject(object.kind, size: Self.iconSize),
                iconColor: nil,
                title: object.displayName,
                titleMatchedRanges: titleMatchedRanges,
                pathIcon: .runtimeEngine(engineID: engineID),
                pathComponents: [engineName, NavigationEntry.imageName(ofImageAt: object.imagePath)]
            )
        case .image(let path):
            let kind = RuntimeImageKind(ofImageAt: path)
            appearance = Appearance(
                icon: .imageKind(kind),
                iconColor: .imageKind(kind),
                title: NavigationEntry.imageName(ofImageAt: path),
                titleMatchedRanges: titleMatchedRanges,
                pathIcon: .runtimeEngine(engineID: engineID),
                pathComponents: [engineName] + [Self.containingFolderName(ofImageAt: path)].compactMap { $0 }
            )
        }
        self.init(item: item, appearance: appearance)
    }

    /// The folder an image is found in: the one holding the bundle nearest to it on its path —
    /// `Frameworks` for `/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit`, never the
    /// `C` inside the bundle — or, outside any bundle, its own directory (`lib` for
    /// `/usr/lib/libobjc.A.dylib`). `nil` for an image at the root.
    static func containingFolderName(ofImageAt imagePath: String) -> String? {
        let directoryNames = Array((imagePath as NSString).pathComponents.dropLast())
        let outerDirectoryNames: ArraySlice<String>
        if let nearestBundleIndex = directoryNames.lastIndex(where: RuntimeImageKind.isBundleDirectoryName) {
            outerDirectoryNames = directoryNames[..<nearestBundleIndex]
        } else {
            outerDirectoryNames = directoryNames[...]
        }
        guard let folderName = outerDirectoryNames.last, folderName != "/" else { return nil }
        return folderName
    }

    /// The size an object's glyph is drawn at, centred in the 32-point slot Xcode's row lays its icon
    /// out in: drawn at 32 points it would stand much larger than the file icons in Xcode's rows,
    /// which leave a margin inside their slot. An image's symbol is drawn as Xcode draws a symbol in
    /// that slot instead (`RuntimeImageKind.icon(inIconSlotOfSide:)` in RuntimeViewerAppUI).
    public static let iconSize: CGFloat = 24

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ContentStartPageItemCellViewModel else { return false }
        return item == other.item && appearance == other.appearance
    }

    public override var hash: Int {
        item.hashValue
    }
}

/// A row opened — from the start page's lists or Open Quickly's bar — and where it goes.
public struct ContentStartPageItemOpening {
    public let item: ContentStartPageItemCellViewModel
    public let destination: SelectionRoute.Destination

    public init(item: ContentStartPageItemCellViewModel, destination: SelectionRoute.Destination) {
        self.item = item
        self.destination = destination
    }
}

extension ContentStartPageItemCellViewModel: Differentiable {
    public var differenceIdentifier: Item { item }

    public func isContentEqual(to source: ContentStartPageItemCellViewModel) -> Bool {
        appearance == source.appearance
    }
}
