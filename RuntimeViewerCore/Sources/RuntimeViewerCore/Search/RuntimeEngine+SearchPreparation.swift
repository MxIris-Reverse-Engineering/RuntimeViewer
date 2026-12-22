public import Combine
import Foundation
import RuntimeViewerCommunication

// MARK: - Public API

extension RuntimeEngine {
    /// Whether `prepareImageForSearch(at:transformer:keepsIndex:)` may be
    /// asked: the process serving this engine is of this build — this one, or
    /// a service the app embeds (the local, file, framework and Mac Catalyst
    /// services). Mirrors `diagnosesImageLoadsOnRequest`: engines do not
    /// exchange versions, and an injected payload of an earlier release drops
    /// its connection on a command it does not know (PR121.73). An engine for
    /// which this is false is indexed the way it always was.
    ///
    /// The Mac Catalyst engine is a `.remote` source with the identity
    /// `RuntimeSource.Identifier.macCatalyst`, which only the app's own Mac
    /// Catalyst service and helper carry.
    public nonisolated var preparesImagesForSearch: Bool {
        switch source {
        case .local, .file, .frameworkInstance, .driverKitCache, .exclaveKitCache:
            return true
        case .remote(_, let identifier, _):
            return identifier == .macCatalyst
        case .bonjour, .localSocket, .directTCP, .injectedTCP, .kernelCache:
            return false
        }
    }

    /// Makes the image at `path` searchable under `transformer`, indexing it
    /// only when no corpus of it is at hand, in the process that serves this
    /// engine — or, for a shared cache image this engine borrows, in its
    /// owner's.
    ///
    /// A corpus in memory or in derived data is taken as it is, nothing
    /// printed (`.restored`); any other image is loaded and indexed, and its
    /// corpus printed and written as derived data (`.built`). When
    /// `keepsIndex` is true the image is indexed afterwards either way — a
    /// restored one is loaded and indexed too — and stays so: the serving
    /// process records it among the images whose index is kept. When it is
    /// false, a restored image is neither loaded nor indexed, and the index
    /// the request builds is removed once the corpus is in derived data —
    /// unless the image was indexed before the request, a load that keeps
    /// its index reached it meanwhile (for the user, for an index batch, for
    /// another preparation keeping it), or it has no derived data to read
    /// its corpus back from. No default: whether the image stays indexed is
    /// the caller's decision.
    ///
    /// Announces the image on `imageDidBecomeSearchablePublisher`, and on
    /// `imageDidIndexPublisher` when it is left indexed, in this process — on
    /// the owner too, for a borrowed image. Cancelling the calling task
    /// withdraws the request, in the serving process too, and with it the
    /// corpus build when nothing else waits for it; an index the request
    /// built by then stays.
    ///
    /// Throws `RuntimeNetworkRequestError.unknownCommand(named:)` without
    /// asking when `preparesImagesForSearch` is false for the engine that
    /// would answer.
    public func prepareImageForSearch(
        at path: String,
        transformer: Transformer.Configuration,
        keepsIndex: Bool
    ) async throws -> RuntimeSearchPreparationResult {
        let owner = sharedCacheOwner(forImageAt: path)
        guard (owner ?? self).preparesImagesForSearch else {
            throw RuntimeNetworkRequestError.unknownCommand(named: PrepareImageForSearchCommand.commandName)
        }
        let result = try await dispatch(PrepareImageForSearchCommand(imagePath: path, transformer: transformer, keepsIndex: keepsIndex))
        if let owner {
            // What `dispatchBorrowedRequest` does for a request that always
            // indexes its image: the owner's corpus and cross-reference work
            // hears of it, and the image counts as indexed for this engine.
            owner.announceSearchPreparation(ofImageAt: path, result: result)
            if result.isIndexed {
                borrowedIndexedImagePaths.insert(canonicalImagePath(path))
            }
        }
        announceSearchPreparation(ofImageAt: path, result: result)
        return result
    }

    /// Each image `prepareImageForSearch(at:transformer:keepsIndex:)` made
    /// searchable, with what it did. Emitted by the engine the caller holds,
    /// in the caller's process, and by the owner of a borrowed image; the
    /// path is the caller's spelling, as on `imageDidIndexPublisher`.
    ///
    /// `nonisolated` for the same reason as `imageDidLoadPublisher`.
    public nonisolated var imageDidBecomeSearchablePublisher: some Publisher<(imagePath: String, result: RuntimeSearchPreparationResult), Never> {
        imageDidBecomeSearchableSubject
    }

    private nonisolated func announceSearchPreparation(ofImageAt imagePath: String, result: RuntimeSearchPreparationResult) {
        imageDidBecomeSearchableSubject.send((imagePath: imagePath, result: result))
        if result.isIndexed {
            imageDidIndexSubject.send(imagePath)
        }
    }
}

// MARK: - Local arm

extension RuntimeEngine {
    /// Reads the corpus back when it can; otherwise indexes the image the way
    /// background indexing does (`_loadImageForBackgroundIndexing(at:keepsIndex:)`,
    /// no reload and no `imageDidLoad`), prints its corpus in the store's
    /// queue, one build at a time, and only then — the corpus written —
    /// decides whether the index goes: the section factories remove only a
    /// section they have finished building. Until the build ends the image
    /// stays indexed, so at most as many indexes are built at once as callers
    /// wait here.
    ///
    /// A request keeping the index records the image in
    /// `indexKeepingImagePaths` before it loads, and indexes an image whose
    /// corpus it read back too; one that does not keep it records nothing,
    /// and removes the index only when no load that keeps it has recorded the
    /// image by then.
    func _prepareImageForSearch(at path: String, transformer: Transformer.Configuration, keepsIndex: Bool) async throws -> RuntimeSearchPreparationResult {
        let imagePath = imageCatalog.canonicalImagePath(path)
        if let restoredImage = await interfaceCorpusStore.searchableCorpus(forImageAt: imagePath, transformer: transformer) {
            guard keepsIndex else {
                return .restored(restoredImage, isIndexed: await _isImageIndexed(path: imagePath))
            }
            // An image that keeps its index — a search batch's root — is
            // indexed whether or not its corpus had to be printed, as an
            // index batch would leave it.
            try Task.checkCancellation()
            try await _loadImageForBackgroundIndexing(at: imagePath, keepsIndex: true)
            return .restored(restoredImage, isIndexed: true)
        }
        try Task.checkCancellation()
        let wasIndexed = await _isImageIndexed(path: imagePath)
        try await _loadImageForBackgroundIndexing(at: imagePath, keepsIndex: keepsIndex)
        let summary = try await interfaceCorpusStore.build(imagePath: imagePath, transformer: transformer)
        guard !keepsIndex, !wasIndexed else {
            return .built(summary, isIndexed: true)
        }
        // Without derived data to read it back from, a corpus the store lets
        // go of could only be printed again from the index.
        let isStored = await interfaceCorpusStore.hasStoredCorpus(for: imagePath, transformer: transformer)
        // Read after the last wait: a load that keeps the index and reached
        // the image while the corpus was being printed has recorded it by now.
        guard isStored, !indexKeepingImagePaths.contains(imagePath) else {
            return .built(summary, isIndexed: true)
        }
        await removeIndex(ofImageAt: imagePath)
        // One that came in while the sections were being removed may have
        // found them built and returned: index the image again for it.
        if indexKeepingImagePaths.contains(imagePath),
           (try? await _loadImageForBackgroundIndexing(at: imagePath, keepsIndex: true)) != nil {
            return .built(summary, isIndexed: true)
        }
        return .built(summary, isIndexed: false)
    }
}

// MARK: - Commands

extension RuntimeEngine {
    /// About one image: the owner of a borrowed shared cache image indexes,
    /// prints and keeps its corpus. Not `indexesSubjectImage`: the image may
    /// be left without an index, or never indexed at all, so
    /// `prepareImageForSearch` announces it from the result instead.
    ///
    /// A progress command that reports no progress, like
    /// `RestoreInterfaceCorporaCommand`: only so its caller can withdraw it
    /// from the serving process. Sent only where `preparesImagesForSearch`
    /// holds, so every peer that serves it knows `cancelRequest`.
    struct PrepareImageForSearchCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeSearchPreparationResult
        typealias Progress = RuntimeEngineEmpty
        let imagePath: String
        let transformer: Transformer.Configuration
        let keepsIndex: Bool
        static var commandName: String { CommandName.prepareImageForSearch.commandName }
        static var cancelsAcrossConnections: Bool { true }
        var subjectImagePath: String? { imagePath }
        func perform(on engine: RuntimeEngine, reportProgress: @escaping @Sendable (RuntimeEngineEmpty) async -> Void) async throws -> RuntimeSearchPreparationResult {
            try await engine._prepareImageForSearch(at: imagePath, transformer: transformer, keepsIndex: keepsIndex)
        }
    }
}
