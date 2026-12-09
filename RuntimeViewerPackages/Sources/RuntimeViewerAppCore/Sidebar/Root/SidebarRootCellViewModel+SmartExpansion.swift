import RuntimeViewerCore

extension SidebarRootCellViewModel {
    /// The rows a double-click on this collapsed row expands, this row first and every row before
    /// its children (proposal `sidebar-smart-folder-expansion`).
    ///
    /// What the row is (`RuntimeImageKind(node:)`) decides how far it opens. A plain folder expands
    /// itself alone, showing what is in it: `Frameworks` shows every framework, each collapsed. A
    /// bundle also expands every plain folder inside it, down to its binaries and to the bundles
    /// nested in it, which show collapsed: `CoreServices.framework` opens `Versions`, `A` and the
    /// `Frameworks` folder holding `LaunchServices.framework`, and `Sample.app` opens `Contents`,
    /// `MacOS`, `Frameworks`, `PlugIns` and `XPCServices`. Empty for a leaf, which is an image.
    ///
    /// Follows the children the row shows — the filtered ones while a filter is on — so a folder
    /// whose children are all filtered out is not expanded.
    public var smartExpansionItems: [SidebarRootCellViewModel] {
        guard !isLeaf else { return [] }
        guard node.kind != .folder else { return [self] }
        var expandedItems: [SidebarRootCellViewModel] = []
        var pendingItems: [SidebarRootCellViewModel] = [self]
        while let item = pendingItems.popLast() {
            expandedItems.append(item)
            // A nested bundle stays a collapsed row; only the plain folders of this bundle open.
            let plainFolders = item.children.filter { !$0.isLeaf && $0.node.kind == .folder }
            pendingItems.append(contentsOf: plainFolders.reversed())
        }
        return expandedItems
    }
}
