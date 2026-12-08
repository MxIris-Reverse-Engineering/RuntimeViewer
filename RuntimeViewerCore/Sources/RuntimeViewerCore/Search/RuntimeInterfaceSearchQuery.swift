import Foundation
import Semantic

// MARK: - Query

public struct RuntimeInterfaceSearchQuery: Hashable, Codable, Sendable {
    public var text: String
    public var matchMode: RuntimeInterfaceSearchMatchMode
    public var isCaseSensitive: Bool
    public var scope: RuntimeInterfaceSearchScope
    /// Matches are collected up to this many across every image; scanning
    /// goes on to count the rest, so `RuntimeInterfaceSearchSummary.totalMatchCount`
    /// is the real total even when `isTruncated` is set.
    public var resultLimit: Int
    /// The options the interfaces are read under — the content pane's — so
    /// only what it shows is found and each line reads as it displays.
    /// `nil` searches everything any options could show. The transformer
    /// part is not consulted: the corpus is already printed with it.
    public var generationOptions: RuntimeObjectInterface.GenerationOptions?
    /// Images read under options of their own, keyed by image path: an image
    /// the app overrides some Generation Options of (proposal
    /// `generation-options-image-overrides`). An image not listed is read
    /// under `generationOptions`. `nil` lists none. A peer that predates it
    /// ignores the key and reads every image under `generationOptions`.
    public var generationOptionsByImagePath: [String: RuntimeObjectInterface.GenerationOptions]?
    /// The images to search, of those with a corpus; `nil` searches all of
    /// them. The Find navigator's scope arrives here, and a search already
    /// shown widens itself this way to an image whose corpus was built after
    /// it ran.
    public var imagePaths: Set<String>?
    /// Whether only the images indexed when the search runs are read, of
    /// those `imagePaths` leaves: the Find navigator's Indexed Images scope,
    /// which leaves out the images searchable without their index (proposal
    /// `corpus-first-search-indexing`). `nil` reads every image with a
    /// corpus, and is what an unlimited query encodes: no key at all. A peer
    /// that predates it ignores the key and reads every image with a corpus
    /// — which there are its indexed images, since it makes no image
    /// searchable without its index.
    public var isLimitedToIndexedImages: Bool?

    public init(
        text: String,
        matchMode: RuntimeInterfaceSearchMatchMode = .containing,
        isCaseSensitive: Bool = false,
        scope: RuntimeInterfaceSearchScope = .all,
        resultLimit: Int = 1000,
        generationOptions: RuntimeObjectInterface.GenerationOptions? = nil,
        generationOptionsByImagePath: [String: RuntimeObjectInterface.GenerationOptions]? = nil,
        imagePaths: Set<String>? = nil,
        isLimitedToIndexedImages: Bool = false
    ) {
        self.text = text
        self.matchMode = matchMode
        self.isCaseSensitive = isCaseSensitive
        self.scope = scope
        self.resultLimit = resultLimit
        self.generationOptions = generationOptions
        self.generationOptionsByImagePath = generationOptionsByImagePath
        self.imagePaths = imagePaths
        self.isLimitedToIndexedImages = isLimitedToIndexedImages ? true : nil
    }

    /// The options the image at `imagePath` is read under: its own when the
    /// query lists it, `generationOptions` otherwise.
    public func generationOptions(forImageAt imagePath: String) -> RuntimeObjectInterface.GenerationOptions? {
        generationOptionsByImagePath?[imagePath] ?? generationOptions
    }
}
