import Foundation
import RuntimeViewerCore

extension RuntimeEngine {
    /// The leaf of the image tree this engine lists for the image at `imagePath` — the node the
    /// sidebar's row for the image stands for, which `SelectionRoute.switchImage(_:)` takes — or
    /// `nil` when the engine lists no such image, as while it is still connecting.
    ///
    /// Paths are compared in the engine's canonical form (`canonicalImagePath(_:)`) as well as
    /// verbatim: the recent images are filed in that form, which can differ from the spelling the
    /// tree uses. A root that is a leaf stands for no image.
    nonisolated func listedImageNode(forImagePath imagePath: String) -> RuntimeImageNode? {
        let wantedCanonicalImagePath = canonicalImagePath(imagePath)
        var pendingNodes = Array(imageNodes.reversed())
        while let node = pendingNodes.popLast() {
            if node.isLeaf {
                guard node.parent != nil else { continue }
                let nodePath = node.path
                if nodePath == imagePath || canonicalImagePath(nodePath) == wantedCanonicalImagePath {
                    return node
                }
            } else {
                pendingNodes.append(contentsOf: node.children.reversed())
            }
        }
        return nil
    }
}
