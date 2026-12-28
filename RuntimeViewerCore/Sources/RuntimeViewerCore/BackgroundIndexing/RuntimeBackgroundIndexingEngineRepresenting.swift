/// Abstraction seam for `RuntimeBackgroundIndexingManager` to interact with a
/// `RuntimeEngine`. Lets tests swap in a fake engine without real dyld I/O.
///
/// Methods that proxy to remote sources via `RuntimeEngine.request { ... } remote: { ... }`
/// are `async throws` because the XPC / TCP transport can fail. Pure-local
/// queries (`canOpenImage`) stay non-throwing.
///
/// Note: the protocol intentionally does NOT expose `MachOImage` —— that type
/// is a non-Sendable struct (contains unsafe pointers); returning it across
/// actor boundaries triggers Swift 6 strict-concurrency errors. Callers that
/// only need to gate recursion can use `canOpenImage(at:)` instead.
///
/// Conformance is `AnyObject, Sendable` so the manager can hold the engine via
/// `unowned let engine`. The engine owns the manager
/// (`RuntimeEngine.backgroundIndexingManager`); making the back-reference
/// non-retaining breaks the cycle that would otherwise leak engine + manager
/// + section caches on every source switch.
protocol RuntimeBackgroundIndexingEngineRepresenting: AnyObject, Sendable {
    func isImageIndexed(path: String) async throws -> Bool
    func loadImageForBackgroundIndexing(at path: String) async throws
    func mainExecutablePath() async throws -> String
    /// Whether the image at `path` can be opened as a MachO. Pure local check.
    func canOpenImage(at path: String) async -> Bool
    /// Returns the LC_RPATH entries for the image at `path`. Empty when the
    /// image cannot be opened.
    func rpaths(for path: String) async throws -> [String]
    /// Returns the resolved dependency dylib paths for the image at `path`,
    /// excluding lazy-load entries. May return nil `resolvedPath` entries for
    /// unresolved install names; the caller marks them failed.
    ///
    /// `ancestorRpaths` are the LC_RPATH entries collected from every loader
    /// walking up the chain to the main executable. dyld's real `@rpath/...`
    /// resolution searches the union of the image's own LC_RPATH and the
    /// LC_RPATH of every loader in the chain, so a child framework that has
    /// no LC_RPATH but is loaded via the host's LC_RPATH still resolves at
    /// runtime. Pass `[]` for the root image; the BFS in
    /// `RuntimeBackgroundIndexingManager.expandDependencyGraph` accumulates
    /// each visited image's own rpaths into the value passed to its children.
    ///
    /// `mainExecutablePath` is fetched once by the BFS at entry and threaded
    /// through every call so a deep dependency graph does not trigger one
    /// `mainExecutablePath()` call per node — a measurable win on remote
    /// (XPC / TCP) sources where each call is a network round-trip.
    func dependencies(for path: String,
                      ancestorRpaths: [String],
                      mainExecutablePath: String)
        async throws -> [(installName: String, resolvedPath: String?)]
    /// Re-reads the engine's image data once a batch has ended: the images it
    /// indexed change what the sidebar and the interface caches show. The
    /// manager calls it once per batch, so every document watching the engine
    /// hears one `.fullReload`, however many documents there are.
    func reloadDataAfterBackgroundIndexing() async

    /// The background indexing of the engine that owns the shared cache image
    /// at `path`, when this engine borrows the image; `nil` when this engine
    /// indexes it itself. A walk hands the borrowed images it reaches over to
    /// their owner's indexing.
    func ownerBackgroundIndexingManager(forImageAt path: String) async -> RuntimeBackgroundIndexingManager?

    /// Whether `path` is an image of the shared cache this engine's owners
    /// keep — one a walk may start from before any process loaded it.
    func isOwnedSharedCacheImage(_ path: String) -> Bool

    /// The name an owner shows the batches it runs for this engine under.
    var borrowerName: String { get }

    /// `loadImageForBackgroundIndexing(at:)` in the process that serves this
    /// engine, a shared cache image it borrows included: what a batch of
    /// `.specializationCandidates` loads.
    func loadImageForBackgroundIndexingInServingProcess(at path: String) async throws

    /// A walk handed `imagePaths` to their owners' indexing.
    func recordHandedOverImages(_ imagePaths: [String]) async

    /// Whether the process serving this engine can prepare images for search;
    /// a search batch on an engine for which it is false runs as an index
    /// batch. See `RuntimeEngine.preparesImagesForSearch`.
    var preparesImagesForSearch: Bool { get }

    /// Whether the image at `path` has a corpus under `transformer`, in memory
    /// or in derived data — what a search walk leaves an image out by. `false`
    /// without asking where the image's corpus cannot be prepared. See
    /// `RuntimeEngine.isImageSearchable(path:transformer:)`.
    func isImageSearchable(path: String, transformer: Transformer.Configuration) async throws -> Bool

    /// What a search batch runs for each of its images in place of
    /// `loadImageForBackgroundIndexing(at:)`. See
    /// `RuntimeEngine.prepareImageForSearch(at:transformer:keepsIndex:)`.
    func prepareImageForSearch(at path: String, transformer: Transformer.Configuration, keepsIndex: Bool) async throws -> RuntimeSearchPreparationResult
}

extension RuntimeBackgroundIndexingEngineRepresenting {
    /// An engine that borrows nothing indexes every image itself.
    func ownerBackgroundIndexingManager(forImageAt path: String) async -> RuntimeBackgroundIndexingManager? {
        nil
    }

    /// An engine that borrows nothing loads every image where it loads any.
    func loadImageForBackgroundIndexingInServingProcess(at path: String) async throws {
        try await loadImageForBackgroundIndexing(at: path)
    }

    func recordHandedOverImages(_ imagePaths: [String]) async {}

    func isOwnedSharedCacheImage(_ path: String) -> Bool {
        false
    }

    var borrowerName: String {
        ""
    }
}
