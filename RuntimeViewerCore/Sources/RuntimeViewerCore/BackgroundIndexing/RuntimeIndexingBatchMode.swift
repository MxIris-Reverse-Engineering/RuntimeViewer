import Foundation

/// How a background indexing batch treats its images.
public enum RuntimeIndexingBatchMode: Sendable, Hashable {
    /// Index every image and keep it indexed — the batches there have always
    /// been.
    case index

    /// Make every image searchable under `transformer`
    /// (`RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`):
    /// an image whose corpus is at hand is read back instead of printed, any
    /// other is indexed, printed and stored. The roots keep their index, the
    /// images the walk reached below them keep theirs only when
    /// `keepsDependencyIndexes` is true; an image that keeps its index is
    /// indexed even when its corpus was read back. The walk goes through
    /// indexed images and leaves out the ones already searchable under
    /// `transformer` — a root only when it is indexed too.
    ///
    /// An engine whose serving process cannot prepare images for search
    /// (`RuntimeEngine.preparesImagesForSearch`) runs the batch as `.index`;
    /// the shared cache images it borrows are handed to their owners as
    /// `.search` all the same.
    case search(transformer: Transformer.Configuration, keepsDependencyIndexes: Bool)
}
