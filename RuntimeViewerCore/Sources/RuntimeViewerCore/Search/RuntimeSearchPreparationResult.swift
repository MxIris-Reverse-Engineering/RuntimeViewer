import Foundation

/// What preparing an image for search did —
/// `RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`.
public enum RuntimeSearchPreparationResult: Codable, Sendable, Hashable {
    /// The corpus was in memory or in derived data under the transformer and
    /// was taken as it is: nothing was printed. `isIndexed` says whether the
    /// image is indexed afterwards — always when the caller kept the index,
    /// which indexes an image the corpus was read back for; otherwise only
    /// when it was indexed already, the request neither loading nor indexing
    /// it.
    case restored(RuntimeInterfaceCorpusRestoredImage, isIndexed: Bool)
    /// The image was indexed and its corpus printed — and written as derived
    /// data where the serving process keeps any. `isIndexed` says whether the
    /// image is still indexed afterwards.
    case built(RuntimeInterfaceCorpusBuildSummary, isIndexed: Bool)

    /// Whether the image is indexed once the preparation is done.
    public var isIndexed: Bool {
        switch self {
        case .restored(_, let isIndexed), .built(_, let isIndexed):
            isIndexed
        }
    }
}
