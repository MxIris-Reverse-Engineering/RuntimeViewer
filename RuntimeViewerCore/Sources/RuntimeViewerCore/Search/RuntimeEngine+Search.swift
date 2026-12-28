import Foundation
import ObjCDeclarationRendering
import ObjCIndexing
import RuntimeViewerCommunication

// MARK: - Public API

extension RuntimeEngine {
    /// Builds — or joins the build of, or returns the already built — corpus
    /// of `imagePath`: every object's interface printed once with
    /// `transformer` and marked for every combination of the Generation
    /// Options — searches read it under the options they carry — plus the
    /// members it declares.
    /// Runs in the process that owns the image; over a connection only the
    /// progress and the summary travel. Cancelling the calling task withdraws
    /// this caller's subscription to the build, not the build itself, unless
    /// no one else is waiting for it. Over a connection the withdrawal
    /// reaches the serving process as a `cancelRequest`, and the caller
    /// returns without waiting for it (see
    /// `RuntimeEngineProgressCommand.cancelsAcrossConnections`).
    ///
    /// `isPrioritized` puts the image at the front of the build queue — an
    /// image the user just opened, say. The image being built at the moment
    /// still finishes first.
    ///
    /// Throws `CancellationError` when the build was given up — by this
    /// caller, or by the store for every subscriber — in whichever process
    /// it ran, and `RuntimeInterfaceCorpusBuildError` when there was nothing
    /// to build.
    public func buildInterfaceCorpus(
        for imagePath: String,
        transformer: Transformer.Configuration,
        isPrioritized: Bool = false,
        onProgress: @escaping @Sendable (RuntimeInterfaceCorpusBuildProgress) async -> Void = { _ in }
    ) async throws -> RuntimeInterfaceCorpusBuildSummary {
        let outcome = try await dispatch(BuildInterfaceCorpusCommand(imagePath: imagePath, transformer: transformer, isPrioritized: isPrioritized), onProgress: onProgress)
        switch outcome {
        case .built(let summary):
            return summary
        case .cancelled:
            throw CancellationError()
        case .imageNotIndexed:
            throw RuntimeInterfaceCorpusBuildError.imageNotIndexed(imagePath: imagePath)
        }
    }

    /// Moves `imagePath`, already queued, to the front of the build queue
    /// without adding a subscription to its build — for a caller that has
    /// asked for the image before. Does nothing when the image is not queued:
    /// built, being built, or never asked for.
    public func prioritizeInterfaceCorpus(for imagePath: String) async throws {
        _ = try await dispatch(PrioritizeInterfaceCorpusCommand(imagePath: imagePath))
    }

    /// Loads into the corpus store whatever corpora the derived data holds
    /// for `imagePaths` under `transformer`, without indexing anything —
    /// what makes images searchable at launch before their sections are
    /// built (proposal `derived-data`). Images without stored corpora
    /// are left alone; an image whose corpus is being printed is left to the
    /// printer. An engine whose serving process keeps no derived data
    /// restores nothing, and a peer that predates the command throws, which
    /// a caller takes for nothing restored. Cancelling the calling task
    /// withdraws the request, in the serving process too.
    public func restoreInterfaceCorpora(
        for imagePaths: [String],
        transformer: Transformer.Configuration
    ) async throws -> RuntimeInterfaceCorpusRestoreResult {
        try await dispatch(RestoreInterfaceCorporaCommand(imagePaths: imagePaths, transformer: transformer))
    }

    /// Text search over every built corpus. Matches arrive through
    /// `onProgress` one image at a time, up to `query.resultLimit` of them;
    /// the summary's total keeps counting past that. Cancelling the calling
    /// task stops the search, in the serving process too, and no batch
    /// reaches `onProgress` afterwards.
    public func searchInterfaces(
        _ query: RuntimeInterfaceSearchQuery,
        onProgress: @escaping @Sendable ([RuntimeInterfaceSearchMatch]) async -> Void
    ) async throws -> RuntimeInterfaceSearchSummary {
        try await dispatch(SearchInterfacesCommand(query: query)) { batch in
            await onProgress(batch.matches)
        }
    }

    /// Member-name search over every built corpus, same delivery and
    /// cancellation as `searchInterfaces`.
    public func searchMembers(
        _ query: RuntimeMemberSearchQuery,
        onProgress: @escaping @Sendable ([RuntimeMemberMatch]) async -> Void
    ) async throws -> RuntimeInterfaceSearchSummary {
        try await dispatch(SearchMembersCommand(query: query)) { batch in
            await onProgress(batch.matches)
        }
    }

    /// The members of `imagePath`'s corpus, object by object, as `options`
    /// show them — `nil` shows every member any options could — or `nil`
    /// when the image has no corpus built. A member is shown under the rule a
    /// member search applies. Each member carries its name, kind, whether it
    /// is static and its line, not its declaration; each object comes without
    /// its `children`. A peer older than the command answers with
    /// `RuntimeNetworkRequestError.isUnknownCommand`.
    public func members(in imagePath: String, shownUnder options: RuntimeObjectInterface.GenerationOptions? = nil) async throws -> [RuntimeObjectMembers]? {
        try await dispatch(CorpusMembersCommand(imagePath: imagePath, options: options))
    }

    /// Ancestor, descendant or conformer trees for every indexed type whose
    /// name matches the query, holding only the types of the query's images
    /// when it names some. Needs no corpus: the relationship tables are built
    /// when an image is indexed. Over a connection, cancelling the calling
    /// task returns it at once and cancels the task answering the query in
    /// the serving process.
    public func typeRelationships(_ query: RuntimeTypeRelationshipsQuery) async throws -> [RuntimeRelationshipTree] {
        try await dispatch(TypeRelationshipsCommand(query: query))
    }

    /// Where every image's corpus stands, plus the resident budget.
    public func interfaceCorpusCoverage() async throws -> RuntimeInterfaceCorpusCoverage {
        try await dispatch(InterfaceCorpusCoverageCommand())
    }

    /// Every image with both sections built — the images a corpus can be
    /// built for. The same predicate as `isImageIndexed(path:)`, answered for
    /// all images at once.
    public func indexedImagePathList() async throws -> [String] {
        try await dispatch(IndexedImagePathsCommand())
    }

    /// Every image a text or member search reads: the corpora in memory and
    /// the ones derived data holds, under whichever transformer they were
    /// printed with. An image can be here without being indexed — its index
    /// removed once its corpus was stored
    /// (`prepareImageForSearch(at:transformer:keepsIndex:)`) — and indexed
    /// without being here, before its corpus is built.
    ///
    /// Asked only of engines served by a process of this build
    /// (`preparesImagesForSearch`): throws
    /// `RuntimeNetworkRequestError.unknownCommand(named:)` without asking for
    /// any other. An engine that borrows shared cache images is answered by
    /// those of its participants that are: its owners, and itself when it is.
    public func searchableImagePathList() async throws -> [String] {
        let command = SearchableImagePathListCommand()
        // What `dispatch(_:)` does for a request about every image, with the
        // gate in between: the participants are taken once, so the request
        // never reaches a serving process the gate kept it from.
        if let participants = spanningParticipants() {
            return try await command.response(across: participants)
        }
        guard preparesImagesForSearch else {
            throw RuntimeNetworkRequestError.unknownCommand(named: SearchableImagePathListCommand.commandName)
        }
        return try await dispatchToServingProcess(command)
    }

    /// Drops one image's corpus, or every corpus when `imagePath` is `nil` —
    /// the one in memory and the one derived data holds alike, which a search
    /// no longer reads back until the image is asked for again. A build under
    /// way for it is cancelled.
    public func evictInterfaceCorpus(for imagePath: String?) async throws {
        _ = try await dispatch(EvictInterfaceCorpusCommand(imagePath: imagePath, keepsStoredCorpora: nil))
    }

    /// Frees the memory every corpus takes in the serving process — the
    /// Report navigator's Eject — and cancels the builds under way. A corpus
    /// derived data holds stays searchable: the next search that needs it
    /// reads it back. A peer that predates this drops every corpus instead,
    /// as `evictInterfaceCorpus(for: nil)` does.
    public func evictResidentInterfaceCorpora() async throws {
        _ = try await dispatch(EvictInterfaceCorpusCommand(imagePath: nil, keepsStoredCorpora: true))
    }

    /// Sets the resident budget of the corpus store; corpora least recently
    /// searched are evicted until the total fits.
    public func setInterfaceCorpusResidentByteLimit(_ byteLimit: Int) async throws {
        _ = try await dispatch(SetInterfaceCorpusResidentByteLimitCommand(byteLimit: byteLimit))
    }
}

// MARK: - Local arms

extension RuntimeEngine {
    /// The cancellation the store ends a build with comes back as
    /// `.cancelled`, a value, so it survives the trip to a caller in another
    /// process; see `RuntimeInterfaceCorpusBuildOutcome`.
    ///
    /// A corpus is printed only for an image whose sections the engine
    /// already built; asking for it never indexes a new image. Indexing here
    /// would bypass both the foreground and the background schedulers, an
    /// image that is not loaded would fail and stay failed, and for a path
    /// dyld does not know, the section factories' file-name fallback would
    /// index a same-named image under that path. An image without both
    /// sections is `.imageNotIndexed` and leaves the store untouched; it is
    /// asked for again once indexed. The build still prints Swift on a
    /// section of its own, made from the image the cached one was made from
    /// (`corpusPrinting(forImageAt:)`).
    func _buildInterfaceCorpus(
        for imagePath: String,
        transformer: Transformer.Configuration,
        isPrioritized: Bool,
        reportProgress: @escaping @Sendable (RuntimeInterfaceCorpusBuildProgress) async -> Void
    ) async throws -> RuntimeInterfaceCorpusBuildOutcome {
        let canonical = imageCatalog.canonicalImagePath(imagePath)
        guard await _isImageIndexed(path: canonical) else { return .imageNotIndexed }
        do {
            let summary = try await interfaceCorpusStore.build(imagePath: canonical, transformer: transformer, isPrioritized: isPrioritized, onProgress: reportProgress)
            return .built(summary)
        } catch is CancellationError {
            return .cancelled
        }
    }

    func _prioritizeInterfaceCorpus(for imagePath: String) async {
        await interfaceCorpusStore.prioritize(imagePath: imageCatalog.canonicalImagePath(imagePath))
    }

    /// Reads, never prints: unlike `_buildInterfaceCorpus`, an image need
    /// not be indexed.
    func _restoreInterfaceCorpora(for imagePaths: [String], transformer: Transformer.Configuration) async -> RuntimeInterfaceCorpusRestoreResult {
        let restoredImages = await interfaceCorpusStore.restore(imagePaths: imagePaths.map(imageCatalog.canonicalImagePath), transformer: transformer)
        return RuntimeInterfaceCorpusRestoreResult(restoredImagesByImagePath: restoredImages)
    }

    /// Gives the corpus store `store` as its derived data — a test's own, in
    /// a temporary directory — or none for `nil`. Before the engine builds or
    /// restores anything: what the store already holds stays.
    func useDerivedDataStore(_ store: RuntimeDerivedDataStore?) async {
        await interfaceCorpusStore.useDerivedData(store)
    }

    func _searchInterfaces(
        _ query: RuntimeInterfaceSearchQuery,
        reportProgress: @escaping @Sendable ([RuntimeInterfaceSearchMatch]) async -> Void
    ) async throws -> RuntimeInterfaceSearchSummary {
        var query = query
        query.imagePaths = query.imagePaths.map { Set($0.map(imageCatalog.canonicalImagePath)) }
        query.generationOptionsByImagePath = query.generationOptionsByImagePath.map { canonicalizingImagePaths($0) }
        let indexedImagePaths = await indexedImagePaths()
        query.imagePaths = Self.searchedImagePaths(of: query.imagePaths, isLimitedToIndexedImages: query.isLimitedToIndexedImages, indexedImagePaths: indexedImagePaths)
        return try await interfaceCorpusStore.searchInterfaces(query, indexedImagePaths: indexedImagePaths, onProgress: reportProgress)
    }

    func _searchMembers(
        _ query: RuntimeMemberSearchQuery,
        reportProgress: @escaping @Sendable ([RuntimeMemberMatch]) async -> Void
    ) async throws -> RuntimeInterfaceSearchSummary {
        var query = query
        query.imagePaths = query.imagePaths.map { Set($0.map(imageCatalog.canonicalImagePath)) }
        query.generationOptionsByImagePath = query.generationOptionsByImagePath.map { canonicalizingImagePaths($0) }
        let indexedImagePaths = await indexedImagePaths()
        query.imagePaths = Self.searchedImagePaths(of: query.imagePaths, isLimitedToIndexedImages: query.isLimitedToIndexedImages, indexedImagePaths: indexedImagePaths)
        return try await interfaceCorpusStore.searchMembers(query, indexedImagePaths: indexedImagePaths, onProgress: reportProgress)
    }

    /// The images a text or member search reads, of those with a corpus: the
    /// query's, and of them only the indexed ones when it is limited to those
    /// — the Find navigator's Indexed Images scope. `nil` reads them all.
    private static func searchedImagePaths(of imagePaths: Set<String>?, isLimitedToIndexedImages: Bool?, indexedImagePaths: Set<String>) -> Set<String>? {
        guard isLimitedToIndexedImages == true else { return imagePaths }
        return imagePaths.map { $0.intersection(indexedImagePaths) } ?? indexedImagePaths
    }

    /// A query's per-image options keyed the way the corpus store keys its
    /// images: the catalog's canonical paths. Two spellings of one image keep
    /// the first.
    private func canonicalizingImagePaths(
        _ optionsByImagePath: [String: RuntimeObjectInterface.GenerationOptions]
    ) -> [String: RuntimeObjectInterface.GenerationOptions] {
        Dictionary(
            optionsByImagePath.map { imagePath, options in (imageCatalog.canonicalImagePath(imagePath), options) },
            uniquingKeysWith: { firstOptions, _ in firstOptions }
        )
    }

    func _members(in imagePath: String, shownUnder options: RuntimeObjectInterface.GenerationOptions?) async -> [RuntimeObjectMembers]? {
        await interfaceCorpusStore.members(in: imageCatalog.canonicalImagePath(imagePath), shownUnder: options)
    }

    func _typeRelationships(_ query: RuntimeTypeRelationshipsQuery) async throws -> [RuntimeRelationshipTree] {
        var query = query
        query.imagePaths = query.imagePaths.map { Set($0.map(imageCatalog.canonicalImagePath)) }
        return try await typeRelationshipsResolver.trees(for: query)
    }

    func _interfaceCorpusCoverage() async -> RuntimeInterfaceCorpusCoverage {
        await interfaceCorpusStore.coverage()
    }

    func _evictInterfaceCorpus(for imagePath: String?, keepsStoredCorpora: Bool) async {
        if let imagePath {
            await interfaceCorpusStore.evict(imagePath: imageCatalog.canonicalImagePath(imagePath))
        } else if keepsStoredCorpora {
            await interfaceCorpusStore.evictResidentCorpora()
        } else {
            await interfaceCorpusStore.evictAll()
        }
    }

    func _setInterfaceCorpusResidentByteLimit(_ byteLimit: Int) async {
        await interfaceCorpusStore.setResidentByteLimit(byteLimit)
    }

    func _searchableImagePaths() async -> Set<String> {
        await interfaceCorpusStore.searchableImagePaths
    }

    /// Every image with both sections cached — the same predicate as
    /// `isImageIndexed(path:)`, over all images at once.
    func indexedImagePaths() async -> Set<String> {
        let objcImagePaths = await objcSectionFactory.cachedImagePaths
        let swiftImagePaths = await swiftSectionFactory.cachedImagePaths
        return objcImagePaths.intersection(swiftImagePaths)
    }
}

// MARK: - Corpus building

extension RuntimeEngine: RuntimeInterfaceCorpusBuilding {
    /// The image's cached sections list its objects, and its Objective-C
    /// families print on the cached Objective-C section, which a print adds
    /// nothing to: the section's index keeps no members, so each print parses
    /// its object, and what it parsed of superclasses and protocols stays in
    /// the build's resolution session, which goes with the build (proposal
    /// `index-memory-slimming`). Its Swift
    /// families print on a section made for this build alone
    /// (`RuntimeSwiftSectionProviding.makeUncachedSection(for:)`): printing
    /// resolves every member and symbol of every Swift definition it prints,
    /// and a definition keeps them for as long as it lives — on the cached
    /// section, which the content pane prints from, they stayed for the life
    /// of the process (proposal `throwaway-corpus-swift-section`).
    ///
    /// That section is made in the background from the start. The listing
    /// does not wait for it, so the build reports its progress at once, and
    /// the Objective-C families, which come first in the listing, print while
    /// it is being made.
    ///
    /// Only for an image with both sections cached, never a new image — see
    /// `_buildInterfaceCorpus`. Missing ones mean the engine let go of them
    /// while the build waited for its turn.
    func corpusPrinting(forImageAt imagePath: String) async throws -> any RuntimeInterfaceCorpusPrinting {
        guard let objcSection = await objcSectionFactory.existingSection(for: imagePath),
              let cachedSwiftSection = await swiftSectionFactory.existingSection(for: imagePath)
        else {
            throw RuntimeInterfaceCorpusBuildError.imageNotIndexed(imagePath: imagePath)
        }
        let hasSwiftObjects = try await !cachedSwiftSection.allObjects().isEmpty
        let swiftSectionFactory = swiftSectionFactory
        let uncachedSwiftSection = Task<(any RuntimeSwiftSectioning)?, any Swift.Error> {
            guard hasSwiftObjects else { return nil }
            return try await swiftSectionFactory.makeUncachedSection(for: imagePath)
        }
        return InterfaceCorpusPrinting(engine: self, objcSection: objcSection, cachedSwiftSection: cachedSwiftSection, uncachedSwiftSection: uncachedSwiftSection)
    }

    /// What one build lists and prints an image with; see
    /// `corpusPrinting(forImageAt:)`. Internal rather than private so a test
    /// can watch its resolution session go.
    final class InterfaceCorpusPrinting: RuntimeInterfaceCorpusPrinting {
        /// For the type index the prints wait for and the SDK's Objective-C
        /// notes (`RuntimeEngine+TypeNames`). Weak: the engine owns the build.
        private weak let engine: RuntimeEngine?

        private let objcSection: any RuntimeObjCSectioning

        private let cachedSwiftSection: any RuntimeSwiftSectioning

        /// The Swift section the Swift families print on, being made since
        /// the build began; `nil` for an image without Swift objects, or one
        /// that cannot be found any more.
        private let uncachedSwiftSection: Task<(any RuntimeSwiftSectioning)?, any Swift.Error>

        /// What the Objective-C prints of this build parsed of superclasses
        /// and protocols, shared by all of them — the families print
        /// concurrently — so each is parsed once per build rather than once
        /// per print. Nothing else holds it: it goes when the store lets go
        /// of this build, finished, cancelled or failed, and nothing parsed
        /// for a corpus outlives it.
        let objcResolutionSession = ObjCResolutionSession()

        init(engine: RuntimeEngine, objcSection: any RuntimeObjCSectioning, cachedSwiftSection: any RuntimeSwiftSectioning, uncachedSwiftSection: Task<(any RuntimeSwiftSectioning)?, any Swift.Error>) {
            self.engine = engine
            self.objcSection = objcSection
            self.cachedSwiftSection = cachedSwiftSection
            self.uncachedSwiftSection = uncachedSwiftSection
        }

        /// A build given up before its Swift families print no longer needs
        /// their section.
        deinit {
            uncachedSwiftSection.cancel()
        }

        func objects() async throws -> [RuntimeObject] {
            let objcObjects = try await objcSection.allObjects()
            let swiftObjects = try await cachedSwiftSection.allObjects()
            return (objcObjects + swiftObjects).flatMap(\.corpusFamily)
        }

        /// A Swift family goes to its section whole, which takes the nested
        /// types' definitions out of their parent's print. Nothing nests in
        /// Objective-C, so each object of such a family is printed on its own.
        /// C++ objects are not in the corpus (`objects()` never lists them),
        /// so a C++ family prints nothing.
        func prints(of family: [RuntimeObject], transformer: Transformer.Configuration) async throws -> [RuntimeInterfaceCorpusPrintOutcome] {
            guard let root = family.first else { return [] }
            switch root.kind {
            case .swift:
                let swiftSection: (any RuntimeSwiftSectioning)?
                do {
                    swiftSection = try await uncachedSwiftSection.value
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    return family.map { _ in .failed("its image's Swift section could not be made for the corpus: \(error)") }
                }
                guard let swiftSection else {
                    return family.map { _ in .empty }
                }
                // The corpus keeps its text: it is printed with the names the
                // type index resolves for the image, not the `__C.` ones it
                // would print while the index is still being built.
                await engine?.waitForTypeIndex(of: swiftSection)
                return try await swiftSection.corpusPrints(of: family, transformer: transformer)
            case .cPlusPlus:
                return family.map { _ in .empty }
            case .objc, .c:
                var outcomes: [RuntimeInterfaceCorpusPrintOutcome] = []
                outcomes.reserveCapacity(family.count)
                for object in family {
                    try Task.checkCancellation()
                    do {
                        // The notes the display prints a class's header with
                        // (`RuntimeEngine.objcHeaderInterface(of:in:options:)`).
                        // With the SDK's, as the display merges them.
                        let inferredNotes = (try? await cachedSwiftSection.objcSwiftImportNotes(for: object)) ?? ObjCSwiftImportNotes()
                        let sdkNotes = await engine?.sdkSwiftImportNotes(for: object, typeIndexPlatformName: objcSection.typeIndexPlatformName, waits: true) ?? ObjCSwiftImportNotes()
                        let swiftImportNotes = inferredNotes.merging(sdkNotes)
                        if let objectPrint = try await objcSection.corpusPrint(for: object, transformer: transformer, swiftImportNotes: swiftImportNotes, resolutionSession: objcResolutionSession) {
                            outcomes.append(.printed(objectPrint))
                        } else {
                            outcomes.append(.empty)
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        outcomes.append(.failed("\(error)"))
                    }
                }
                return outcomes
            }
        }
    }
}

// MARK: - Commands

extension RuntimeEngine {
    /// Answers with an outcome rather than a bare summary: the command is as
    /// new as the corpus, so its reply could take the shape a cancellation
    /// needs to cross a connection.
    struct BuildInterfaceCorpusCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeInterfaceCorpusBuildOutcome
        typealias Progress = RuntimeInterfaceCorpusBuildProgress
        let imagePath: String
        let transformer: Transformer.Configuration
        let isPrioritized: Bool
        static var commandName: String { CommandName.buildInterfaceCorpus.commandName }
        static var cancelsAcrossConnections: Bool { true }
        var subjectImagePath: String? { imagePath }
        func perform(on engine: RuntimeEngine, reportProgress: @escaping @Sendable (RuntimeInterfaceCorpusBuildProgress) async -> Void) async throws -> RuntimeInterfaceCorpusBuildOutcome {
            try await engine._buildInterfaceCorpus(for: imagePath, transformer: transformer, isPrioritized: isPrioritized, reportProgress: reportProgress)
        }
    }

    struct PrioritizeInterfaceCorpusCommand: RuntimeEngineCommand {
        let imagePath: String
        static var commandName: String { CommandName.prioritizeInterfaceCorpus.commandName }
        var subjectImagePath: String? { imagePath }
        func perform(on engine: RuntimeEngine) async throws -> RuntimeEngineEmpty {
            await engine._prioritizeInterfaceCorpus(for: imagePath)
            return RuntimeEngineEmpty()
        }
    }

    /// A progress command that reports no progress, like
    /// `TypeRelationshipsCommand`: only so its caller can withdraw it from
    /// the serving process.
    struct RestoreInterfaceCorporaCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeInterfaceCorpusRestoreResult
        typealias Progress = RuntimeEngineEmpty
        let imagePaths: [String]
        let transformer: Transformer.Configuration
        static var commandName: String { CommandName.restoreInterfaceCorpora.commandName }
        static var cancelsAcrossConnections: Bool { true }
        func perform(on engine: RuntimeEngine, reportProgress: @escaping @Sendable (RuntimeEngineEmpty) async -> Void) async throws -> RuntimeInterfaceCorpusRestoreResult {
            await engine._restoreInterfaceCorpora(for: imagePaths, transformer: transformer)
        }
    }

    struct SearchInterfacesCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeInterfaceSearchSummary
        typealias Progress = RuntimeInterfaceSearchBatch
        let query: RuntimeInterfaceSearchQuery
        static var commandName: String { CommandName.searchInterfaces.commandName }
        static var cancelsAcrossConnections: Bool { true }
        func perform(on engine: RuntimeEngine, reportProgress: @escaping @Sendable (RuntimeInterfaceSearchBatch) async -> Void) async throws -> RuntimeInterfaceSearchSummary {
            try await engine._searchInterfaces(query) { matches in
                await reportProgress(RuntimeInterfaceSearchBatch(matches))
            }
        }
    }

    struct SearchMembersCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeInterfaceSearchSummary
        typealias Progress = RuntimeMemberSearchBatch
        let query: RuntimeMemberSearchQuery
        static var commandName: String { CommandName.searchMembers.commandName }
        static var cancelsAcrossConnections: Bool { true }
        func perform(on engine: RuntimeEngine, reportProgress: @escaping @Sendable (RuntimeMemberSearchBatch) async -> Void) async throws -> RuntimeInterfaceSearchSummary {
            try await engine._searchMembers(query) { matches in
                await reportProgress(RuntimeMemberSearchBatch(matches))
            }
        }
    }

    /// About one image: the engine that owns a borrowed shared cache image
    /// keeps its corpus, and answers.
    struct CorpusMembersCommand: RuntimeEngineCommand {
        typealias Response = [RuntimeObjectMembers]?
        let imagePath: String
        let options: RuntimeObjectInterface.GenerationOptions?
        static var commandName: String { CommandName.corpusMembers.commandName }
        var subjectImagePath: String? { imagePath }
        func perform(on engine: RuntimeEngine) async throws -> [RuntimeObjectMembers]? {
            await engine._members(in: imagePath, shownUnder: options)
        }
    }

    /// A progress command that reports no progress: only so its caller can
    /// withdraw it from the serving process. The command is as new as
    /// `cancelRequest`, so changing its shape cost no peer anything.
    struct TypeRelationshipsCommand: RuntimeEngineProgressCommand {
        typealias Response = [RuntimeRelationshipTree]
        typealias Progress = RuntimeEngineEmpty
        let query: RuntimeTypeRelationshipsQuery
        static var commandName: String { CommandName.typeRelationships.commandName }
        static var cancelsAcrossConnections: Bool { true }
        func perform(on engine: RuntimeEngine, reportProgress: @escaping @Sendable (RuntimeEngineEmpty) async -> Void) async throws -> [RuntimeRelationshipTree] {
            try await engine._typeRelationships(query)
        }
    }

    struct IndexedImagePathsCommand: RuntimeEngineCommand {
        static var commandName: String { CommandName.indexedImagePaths.commandName }
        func perform(on engine: RuntimeEngine) async throws -> [String] {
            await engine.indexedImagePaths().sorted()
        }
    }

    /// About every image: each participant lists the corpora its own store
    /// holds. Sent only where `preparesImagesForSearch` holds.
    struct SearchableImagePathListCommand: RuntimeEngineCommand {
        static var commandName: String { CommandName.searchableImagePathList.commandName }
        func perform(on engine: RuntimeEngine) async throws -> [String] {
            await engine._searchableImagePaths().sorted()
        }
    }

    struct InterfaceCorpusCoverageCommand: RuntimeEngineCommand {
        static var commandName: String { CommandName.interfaceCorpusCoverage.commandName }
        func perform(on engine: RuntimeEngine) async throws -> RuntimeInterfaceCorpusCoverage {
            await engine._interfaceCorpusCoverage()
        }
    }

    /// `keepsStoredCorpora` is optional so that the command decodes from a
    /// peer that predates it, and one that predates it ignores it.
    struct EvictInterfaceCorpusCommand: RuntimeEngineCommand {
        let imagePath: String?
        let keepsStoredCorpora: Bool?
        static var commandName: String { CommandName.evictInterfaceCorpus.commandName }
        /// One image's corpus is that image's owner's to drop; every corpus is
        /// this engine's own.
        var subjectImagePath: String? { imagePath }
        func perform(on engine: RuntimeEngine) async throws -> RuntimeEngineEmpty {
            await engine._evictInterfaceCorpus(for: imagePath, keepsStoredCorpora: keepsStoredCorpora ?? false)
            return RuntimeEngineEmpty()
        }
    }

    struct SetInterfaceCorpusResidentByteLimitCommand: RuntimeEngineCommand {
        let byteLimit: Int
        static var commandName: String { CommandName.setInterfaceCorpusResidentByteLimit.commandName }
        func perform(on engine: RuntimeEngine) async throws -> RuntimeEngineEmpty {
            await engine._setInterfaceCorpusResidentByteLimit(byteLimit)
            return RuntimeEngineEmpty()
        }
    }
}
