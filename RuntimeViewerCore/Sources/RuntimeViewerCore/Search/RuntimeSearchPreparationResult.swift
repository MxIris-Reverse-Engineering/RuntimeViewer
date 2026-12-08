import Foundation

/// What preparing an image for search did —
/// `RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`.
public enum RuntimeSearchPreparationResult: Codable, Sendable, Hashable {
    /// The corpus was in memory or in derived data under the transformer; the
    /// image was neither loaded nor indexed.
    case restored(RuntimeInterfaceCorpusRestoredImage)
    /// The image was indexed and its corpus printed — and written as derived
    /// data where the serving process keeps any. `isIndexed` says whether the
    /// image is still indexed afterwards.
    case built(RuntimeInterfaceCorpusBuildSummary, isIndexed: Bool)
}
