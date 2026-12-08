extension RuntimeEngine {
    /// The name of a RuntimeEngine command, as a short name plus the namespace
    /// prefix every peer matches on.
    ///
    /// A `RawRepresentable` struct rather than an enum so that **another module
    /// can declare commands of its own** — the whole point of
    /// ``RuntimeEngine/addCommandExtension(named:install:)``. The type is
    /// `public` for that reason; the built-in constants below deliberately are
    /// not, because a command name Core uses internally is not API and opening
    /// it would freeze every one of them.
    ///
    /// What is lost against the old enum is `CaseIterable`, and with it the
    /// compile-time guarantee that no two cases share a name. That check moved
    /// to ``RuntimeEngineCommandRegistrar``, which rejects a duplicate as it is
    /// installed — strictly stronger, because it also catches two extension
    /// modules that collide without either knowing about the other.
    public struct CommandName: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
        /// The short name, which is what a declaration site writes:
        /// `imageList`, `processList` and the like.
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(_ rawValue: String) {
            self.rawValue = rawValue
        }

        /// The namespace every command name carries, whichever module declares
        /// it. **Not to be changed.**
        ///
        /// It is half of the wire contract: a peer matches on the assembled
        /// string, and payloads already installed on devices and verified there
        /// match on this prefix. Commands that move to another module still
        /// assemble the same string, so moving them costs the wire format
        /// nothing — that is deliberate. A "cleaner" prefix naming the module a
        /// command now lives in would turn every deployed payload into a peer
        /// that cannot recognize it.
        public static let namespacePrefix = "com.RuntimeViewer.RuntimeViewerCore.RuntimeEngine."

        /// The full string a peer matches on.
        public var commandName: String {
            Self.namespacePrefix + rawValue
        }

        public var description: String {
            commandName
        }
    }
}

// MARK: - Built-in commands

/// Core's own commands. Internal on purpose — see the type's note.
extension RuntimeEngine.CommandName {
    static let imageList = Self("imageList")
    static let imageNodes = Self("imageNodes")
    static let loadImage = Self("loadImage")
    /// `loadImage` as a `RuntimeEngineProgressCommand`: same work, but the
    /// section factories' indexing progress is pushed back to the caller.
    /// A separate command rather than a widening of `loadImage`, because
    /// a progress request ships a different wire envelope.
    static let loadImageWithProgress = Self("loadImageWithProgress")
    /// Retraces a refused load in the serving process; sent only to engines
    /// of this build (`RuntimeEngine.diagnosesImageLoadsOnRequest`).
    static let diagnoseImageLoad = Self("diagnoseImageLoad")
    static let isImageLoaded = Self("isImageLoaded")
    static let isImageIndexed = Self("isImageIndexed")
    /// Whether an image has a corpus under a transformer, for a search
    /// batch's walk; sent only to engines of this build
    /// (`RuntimeEngine.preparesImagesForSearch`).
    static let isImageSearchable = Self("isImageSearchable")
    static let mainExecutablePath = Self("mainExecutablePath")
    static let loadImageForBackgroundIndexing = Self("loadImageForBackgroundIndexing")
    static let canOpenImage = Self("canOpenImage")
    static let rpathsForImage = Self("rpathsForImage")
    static let dependenciesForImage = Self("dependenciesForImage")
    static let runtimeObjectHierarchy = Self("runtimeObjectHierarchy")
    /// The superclasses as runtime objects, for the Inspector's class
    /// hierarchy; see `RuntimeEngine.superclassChain(for:)`.
    static let runtimeObjectSuperclassChain = Self("runtimeObjectSuperclassChain")
    /// The protocols a protocol refines, as a tree, for the Inspector's
    /// protocol hierarchy; see `RuntimeEngine.refinedProtocolTree(for:)`.
    static let runtimeObjectRefinedProtocolTree = Self("runtimeObjectRefinedProtocolTree")
    static let runtimeRelationshipsForObject = Self("runtimeRelationshipsForObject")
    static let runtimeCounterpartForObject = Self("runtimeCounterpartForObject")
    static let runtimeObjectInfo = Self("runtimeObjectInfo")
    static let imageNameOfClassName = Self("imageNameOfClassName")
    static let observeRuntime = Self("observeRuntime")
    static let runtimeInterfaceExportModuleInfo = Self("runtimeInterfaceExportModuleInfo")
    static let runtimeInterfaceForRuntimeObjectInImageWithOptions = Self("runtimeInterfaceForRuntimeObjectInImageWithOptions")
    static let runtimeObjectsOfKindInImage = Self("runtimeObjectsOfKindInImage")
    static let runtimeObjectsInImage = Self("runtimeObjectsInImage")
    static let imageDidLoad = Self("imageDidLoad")
    static let memberAddresses = Self("memberAddresses")
    /// The source files of private discriminators, recovered in the engine process from the
    /// image's own names; see `RuntimeEngine.privateDeclarationSourceFiles(forDiscriminators:inImage:)`.
    static let privateDeclarationSourceFiles = Self("privateDeclarationSourceFiles")
    static let engineList = Self("engineList")
    static let engineListChanged = Self("engineListChanged")
    /// Shared side channel for `RuntimeEngineProgressCommand` pushes.
    /// Carries `RuntimeEngineProgressPush` frames routed by token, so a
    /// single command name serves every progress-bearing command type.
    static let progressEvent = Self("progressEvent")
    /// Withdraws one request the peer is serving, named by the
    /// `requestIdentifier` its envelope carried. Expects no reply, and is
    /// sent only for command types that opt in through
    /// `RuntimeEngineProgressCommand.cancelsAcrossConnections`.
    static let cancelRequest = Self("cancelRequest")
    static let specializationRequest = Self("specializationRequest")
    static let specializationRequestForCandidate = Self("specializationRequestForCandidate")
    static let runtimePreflight = Self("runtimePreflight")
    static let specialize = Self("specialize")
    static let dataDidChange = Self("dataDidChange")
    /// `reloadData(isReloadImageNodes:)` forwarded to the process that
    /// owns the images, so a client engine never reads its own dyld state.
    static let reloadData = Self("reloadData")
    /// `typeIndexStatus()`: where the serving process's SDK type index stands.
    /// A question about the serving process itself, so it stays with the
    /// engine it was sent to.
    static let typeIndexStatus = Self("typeIndexStatus")
    /// The Find navigator's commands; see `RuntimeEngine+Search.swift`.
    static let buildInterfaceCorpus = Self("buildInterfaceCorpus")
    static let prioritizeInterfaceCorpus = Self("prioritizeInterfaceCorpus")
    /// Reads stored corpora without printing; see `RuntimeEngine.restoreInterfaceCorpora(for:transformer:)`.
    static let restoreInterfaceCorpora = Self("restoreInterfaceCorpora")
    /// Makes one image searchable, indexing it only when no corpus of it is
    /// at hand; sent only to engines of this build
    /// (`RuntimeEngine.preparesImagesForSearch`).
    static let prepareImageForSearch = Self("prepareImageForSearch")
    static let searchInterfaces = Self("searchInterfaces")
    static let searchMembers = Self("searchMembers")
    /// Every member of one image's corpus, object by object; see
    /// `RuntimeEngine.members(in:shownUnder:)`.
    static let corpusMembers = Self("corpusMembers")
    static let typeRelationships = Self("typeRelationships")
    static let interfaceCorpusCoverage = Self("interfaceCorpusCoverage")
    static let indexedImagePaths = Self("indexedImagePaths")
    /// Every image with a corpus in memory or in derived data; sent only to
    /// engines of this build (`RuntimeEngine.preparesImagesForSearch`).
    static let searchableImagePathList = Self("searchableImagePathList")
    static let evictInterfaceCorpus = Self("evictInterfaceCorpus")
    static let setInterfaceCorpusResidentByteLimit = Self("setInterfaceCorpusResidentByteLimit")
    /// The `DYLD_ROOT_PATH` of the process that owns the peer's images;
    /// see `RuntimeEngine+ImagePathCanonicalization.swift`.
    static let dyldRootPath = Self("dyldRootPath")
}
