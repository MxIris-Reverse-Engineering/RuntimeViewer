import MachOKit
public import FoundationToolbox
public import Foundation
public import Combine
public import RuntimeViewerCommunication
import Demangling
import ObjCDeclarationRendering
import OrderedCollections

// MARK: - RuntimeEngine.State

extension RuntimeEngine {
    /// Represents the current state of the RuntimeEngine.
    public enum State: Sendable, Equatable {
        /// The engine is being initialized.
        case initializing

        /// The engine is running locally without a remote connection.
        case localOnly

        /// The engine is attempting to connect to a remote source.
        case connecting

        /// The engine is connected to a remote source.
        case connected

        /// The engine has been disconnected from the remote source.
        case disconnected(error: RuntimeConnectionError?)

        /// Returns `true` if the engine is ready to process requests.
        public var isReady: Bool {
            switch self {
            case .localOnly,
                 .connected:
                return true
            case .initializing,
                 .connecting,
                 .disconnected:
                return false
            }
        }
    }
}

// MARK: - RuntimeEngine

@Loggable(.private)
public actor RuntimeEngine {
    /// This Mac's runtime. Where its work happens is the process's own
    /// business: a process whose bundle embeds the local XPC
    /// service — the app — connects to it and forwards everything, so it
    /// never dlopens an image itself; every other process (the service
    /// itself, the standalone CLI host, the Catalyst helper and service, a test) loads
    /// and indexes in process. See ``RuntimeLocalService``.
    public static let local: RuntimeEngine = {
        let runtimeEngine = RuntimeEngine(source: .local)
        Task {
            await runtimeEngine.connectReportingFailure(credential: RuntimeLocalService.embeddedServiceCredential)
        }
        return runtimeEngine
    }()

    /// Callback for serving engine list requests. Set by RuntimeEngineManager.
    public static var engineListProvider: (() async -> [RuntimeRemoteEngineDescriptor])?

    /// Callback for handling engine list change notifications. Set by RuntimeEngineManager.
    public static var engineListChangedHandler: (([RuntimeRemoteEngineDescriptor], RuntimeEngine) async -> Void)?

    /// Globally unique identifier for this engine instance.
    public nonisolated let engineID: String

    public nonisolated let source: RuntimeSource

    /// The stable persistence identity of the peer this engine talks to.
    ///
    /// Every key the app files this peer's data under — bookmarks, sidebar
    /// autosave state — comes from here rather than from ``source``, whose
    /// display name collides between peers and whose Bonjour identifier
    /// carries a process identifier that changes on every relaunch.
    ///
    /// Injected by whoever builds the engine, because only they hold the
    /// identity: a directly-discovered Bonjour peer publishes it in its TXT
    /// record, and a mirrored engine receives it on the wire. Everything else
    /// already names itself stably and is derived from ``source``.
    public nonisolated let bookmarkScope: RuntimeBookmarkScope

    public nonisolated let hostInfo: RuntimeHostInfo

    public nonisolated let originChain: [String]

    /// Whether this engine should load and push runtime data to connected clients.
    /// Set to `false` for management-only engines (e.g. Bonjour server) that only handle engine list operations.
    public nonisolated let pushesRuntimeData: Bool

    /// Whether requests leave this process: a client of a remote source, the
    /// `.local` engine handing its work to the process that runs this Mac's
    /// runtime, or a file's or a framework instance's engine handing it to
    /// its own service instance. Everything that used to test
    /// `source.remoteRole?.isClient` tests this instead.
    public var forwardsRequests: Bool {
        source.remoteRole?.isClient == true || forwardsToServiceProcess
    }

    // MARK: - State Management

    private var connectionStateCancellable: AnyCancellable?

    /// Consumes connection-state events strictly in arrival order. The Combine
    /// sink only forwards into an unbounded `AsyncStream`; this single task
    /// applies them one at a time. Spawning a `Task` per event (the previous
    /// shape) let the actor hops race, so a fast disconnect→connect pair could
    /// be applied out of order — leaving the engine stuck at `.disconnected` or
    /// mis-sequencing the `needsReregistrationOnConnect` handshake.
    private var connectionStateTask: Task<Void, Never>?
    private var connectionStateContinuation: AsyncStream<RuntimeConnectionState>.Continuation?

    /// Flag indicating that message handlers need to be re-registered on next connection.
    /// Set to `true` when a server connection disconnects, so that reconnection
    /// triggers handler re-registration and data push.
    private var needsReregistrationOnConnect = false

    private nonisolated let stateSubject = CurrentValueSubject<State, Never>(.initializing)

    /// Publisher that emits engine state changes.
    public nonisolated var statePublisher: some Publisher<State, Never> {
        stateSubject
    }

    /// The current engine state.
    public nonisolated var state: State {
        stateSubject.value
    }

    // MARK: - Data Properties

    public private(set) var imageList: [String] = []

    public internal(set) var loadedImagePaths: Set<String> = []

    /// The images whose index stays in this process: `removeIndex(ofImageAt:)`
    /// is never asked for them on behalf of search. An image is recorded by
    /// every load that keeps its index — a request made for the user
    /// (`loadImage(at:)`, `objects(in:)` and their progress-bearing forms,
    /// whether it builds the sections or finds them built), a background load
    /// (`loadImageForBackgroundIndexing(at:)`, which an `.index` batch, a
    /// search walk loading a root to read its dependencies and a
    /// specialization's candidates make) and a search preparation that keeps
    /// the index — each as it starts, before it touches the sections, so a
    /// preparation deciding whether to remove the index sees a load under
    /// way. A load that fails leaves the image recorded, which only spares an
    /// index that some other load built. A search preparation that
    /// does not keep the index records nothing. Canonical paths.
    var indexKeepingImagePaths: Set<String> = []

    private nonisolated let imageNodesSubject = CurrentValueSubject<[RuntimeImageNode], Never>([])

    public nonisolated var imageNodes: [RuntimeImageNode] {
        get { imageNodesSubject.value }
    }

    /// Publisher that emits image node changes. Accessible from any isolation context.
    public nonisolated var imageNodesPublisher: some Publisher<[RuntimeImageNode], Never> {
        imageNodesSubject
    }

    /// Fine-grained data-change events. Prefer this over `reloadDataPublisher`
    /// when the consumer can apply incremental updates (e.g. the sidebar
    /// inserting a single specialized child rather than rebuilding its tree).
    public nonisolated var dataChangePublisher: some Publisher<RuntimeDataChange, Never> {
        dataChangeSubject
    }

    // Internal, not private: a load an owner made for this engine sends a
    // reload from RuntimeEngine+SharedCache.swift.
    nonisolated let dataChangeSubject = PassthroughSubject<RuntimeDataChange, Never>()

    // MARK: - Shared Cache Owners

    /// The engines this one borrows shared cache images from; `nil` while it
    /// serves every image itself. A subject, like `imageNodesSubject`, so
    /// that routing a request reads it from any isolation context without a
    /// hop. See `RuntimeEngine+SharedCache.swift`.
    nonisolated let sharedCacheOwnersSubject = CurrentValueSubject<RuntimeSharedCacheOwners?, Never>(nil)

    /// The shared cache images an owner loaded for this engine —
    /// `loadImage(at:)` on one of them — which `isImageLoaded(path:)` counts
    /// as loaded, whatever the serving process has loaded. Canonical paths.
    var borrowedLoadedImagePaths: Set<String> = []

    /// The shared cache images an owner indexed for this engine — on a
    /// request of this engine, or handed over by its background indexing —
    /// which a specialization of this engine's own types has its serving
    /// process index too, so their types stay candidates there. Canonical
    /// paths.
    var borrowedIndexedImagePaths: Set<String> = []

    /// The owners' data changes this engine forwards: a specialization an
    /// owner registered for an image this engine borrows reaches this
    /// engine's observers too. See `RuntimeEngine+SharedCache.swift`.
    var sharedCacheOwnerSubscriptions: [AnyCancellable] = []

    /// Back-compat unit signal derived from `dataChangePublisher`. Fires only
    /// for `.fullReload` events; subscribers wanting `.specializationAdded`
    /// (or any future fine-grained change) must use `dataChangePublisher`.
    public nonisolated var reloadDataPublisher: some Publisher<Void, Never> {
        dataChangeSubject
            .compactMap { change -> Void? in
                if case .fullReload = change { return () }
                return nil
            }
    }

    /// Publisher that emits the image path each time `loadImage(at:)` succeeds.
    ///
    /// Fires on the local arm immediately after the image has been loaded and
    /// its ObjC/Swift sections cached. On a client engine, it fires when the
    /// server forwards an `.imageDidLoad` event (handled by
    /// `setupMessageHandlerForClient`).
    ///
    /// Marked `nonisolated` so subscribers (including Combine sinks in tests
    /// and downstream coordinators) can attach without an actor hop.
    public nonisolated var imageDidLoadPublisher: some Publisher<String, Never> {
        imageDidLoadSubject
    }

    private nonisolated let imageDidLoadSubject = PassthroughSubject<String, Never>()

    /// Publisher that emits an image's path each time this engine's API
    /// returns with the image indexed: `objects(in:)`,
    /// `objectsWithProgress(in:)`, both `loadImage(at:)` overloads and
    /// `loadImageForBackgroundIndexing(at:)` — the calls whose contract is
    /// that both sections exist when they return.
    ///
    /// Emitted by the engine the caller holds, in the caller's process, so a
    /// client engine reports what its own requests indexed without a message
    /// from the peer, whatever the peer's release. An image already indexed is
    /// reported again; subscribers deduplicate. The path is the caller's
    /// spelling, not the canonical one — see `canonicalImagePath(_:)`.
    ///
    /// `nonisolated` for the same reason as `imageDidLoadPublisher`.
    public nonisolated var imageDidIndexPublisher: some Publisher<String, Never> {
        imageDidIndexSubject
    }

    // Internal, not private: `loadImageForBackgroundIndexing(at:)` emits it
    // from RuntimeEngine+BackgroundIndexing.swift.
    nonisolated let imageDidIndexSubject = PassthroughSubject<String, Never>()

    // Internal, not private: `prepareImageForSearch(at:transformer:keepsIndex:)`
    // emits it, and declares its publisher, in RuntimeEngine+SearchPreparation.swift.
    nonisolated let imageDidBecomeSearchableSubject = PassthroughSubject<(imagePath: String, result: RuntimeSearchPreparationResult), Never>()

    /// In-flight progress routes keyed by the per-round-trip token minted in
    /// `dispatch(_:onProgress:)`. Inbound `progressEvent` pushes look up
    /// their token here and forward the decoded payload to the awaiting
    /// call's `onProgress` closure. Token routing (rather than a shared
    /// subject) keeps concurrent progress-bearing requests from
    /// cross-talking.
    private var progressRoutes: [String: @Sendable (Data) async -> Void] = [:]

    /// The token of this engine's listener on the process's type index, once
    /// a print asked the index for something (`startObservingTypeIndex()`).
    var typeIndexListenerToken: UUID?

    /// The root `canonicalImagePath(_:)` applies: this process's own, until a
    /// client connection learns the serving process's.
    nonisolated let servingDyldRootPath = RuntimeEngineDyldRootPath(ProcessInfo.processInfo.environment["DYLD_ROOT_PATH"])

    /// The question to the peer about its root under way; see
    /// `learnServingDyldRootPath()`.
    private var servingDyldRootPathTask: Task<Void, Never>?

    /// The requests this engine serves on its connection as a server that
    /// the requesting peer can still withdraw. One for the connection's
    /// life, so a request survives the handlers being installed again after
    /// a reconnect.
    private let inboundRequests = RuntimeEngineInboundRequests()

    /// Where this engine's images come from when it serves them itself: the
    /// images dyld loaded into this process. A forwarding engine has one too,
    /// and never consults it.
    nonisolated let imageCatalog: any RuntimeImageCatalog

    let objcSectionFactory: any RuntimeObjCSectionProviding

    let swiftSectionFactory: any RuntimeSwiftSectionProviding

    /// Built only for the images something asked the C++ objects of; see
    /// `RuntimeCPlusPlusSectionProviding`.
    let cPlusPlusSectionFactory: any RuntimeCPlusPlusSectionProviding

    /// Cross-image relationship resolver. Owns the `relationships(for:)`
    /// computation so this engine file carries only the dispatch wrapper.
    let relationshipsResolver: any RuntimeRelationshipsResolving

    /// The Find navigator's relationship trees (ancestors, descendants,
    /// conformers) and the Inspector's hierarchies, from the same relationship
    /// graph.
    let typeRelationshipsResolver: any RuntimeTypeRelationshipsResolving

    private let communicator = RuntimeCommunicator()

    /// The connection to the sender or receiver, established by `connect()`.
    private var connection: (any RuntimeConnection)?

    /// This process's own address on the route to this engine's peer, as the
    /// peer would have to dial it — `nil` for the transports that cannot say,
    /// which is all of them but a live network connection.
    ///
    /// Read, not stored: the path can move under a connection, and a value
    /// captured at connect time would outlive the interface it names.
    ///
    /// One caller: injecting into a process on this engine's machine has to tell
    /// the payload where to report, and this connection is what knows. See
    /// ``RuntimePayloadRendezvous``.
    public var localAddressSeenByPeer: RuntimeLocalAddressReachability {
        connection?.localAddressSeenByPeer
            ?? .unknown(reason: "this engine has no connection")
    }

    /// `connect(credential:)` was given a credential for the `.local`, a `.file`
    /// or a `.frameworkInstance` source: this engine's work happens in another
    /// process, and `connection` leads there. Set from the start for the last
    /// two when `init(source:…)` makes them, before they have a connection.
    private var forwardsToServiceProcess: Bool

    /// Whether a credential moves `source`'s work into another process. Only
    /// `.local`, `.file`, `.frameworkInstance`, `.driverKitCache`,
    /// `.kernelCache` and `.exclaveKitCache` are identities rather than
    /// transports; every other source names its transport through `remoteRole`.
    private static func credentialMovesWorkOutOfProcess(for source: RuntimeSource) -> Bool {
        switch source {
        case .local, .file, .frameworkInstance, .driverKitCache, .kernelCache, .exclaveKitCache:
            return true
        case .remote, .bonjour, .localSocket, .directTCP, .injectedTCP:
            return false
        }
    }

    /// Coordinator for background indexing batches that load and index images
    /// without blocking the main runtime data flow. `lazy` so it captures
    /// `self` only after all other stored properties are initialized; the
    /// actor's isolation guarantees the lazy initialization is single-threaded.
    public private(set) lazy var backgroundIndexingManager: RuntimeBackgroundIndexingManager =
        .init(engine: self)

    /// Every searchable interface of this engine's images, built on demand
    /// by the Find navigator; `lazy` for the same reason as
    /// `backgroundIndexingManager`. It reads and writes the process's derived
    /// data when the process turned it on — see `RuntimeDerivedData` — and a
    /// test gives it a store of its own through `useDerivedDataStore(_:)`, or
    /// puts a store of its own in its place through `useInterfaceCorpusStore(_:)`.
    private(set) lazy var interfaceCorpusStore: RuntimeInterfaceCorpusStore = .init(builder: self, derivedData: Self.processDerivedDataStore)

    /// Puts `store` in place of the engine's corpus store — a test's own, one
    /// that holds a build where the test wants it. Before the engine builds or
    /// restores anything: what the replaced store holds is gone.
    func useInterfaceCorpusStore(_ store: RuntimeInterfaceCorpusStore) {
        interfaceCorpusStore = store
    }

    /// An engine for `source` whose images, when it reads any itself, are
    /// this process's own.
    ///
    /// A `.file` source is the exception: an engine made here for one reads
    /// nothing in this process — it is the handle on a file another process
    /// reads, which `init(reading:engineID:hostInfo:)` makes the engine for —
    /// so it forwards every request from the start. Until
    /// `connect(credential:)` reaches that process, a request fails rather
    /// than being answered from this process's images: the app shows a window
    /// on such an engine while the file is still being read.
    public init(
        source: RuntimeSource,
        engineID: String = UUID().uuidString,
        hostInfo: RuntimeHostInfo = RuntimeHostInfo(
            hostID: RuntimeNetworkBonjour.localInstanceID,
            hostName: RuntimeNetworkBonjour.localHostName,
        ),
        originChain: [String] = [RuntimeNetworkBonjour.localInstanceID],
        pushesRuntimeData: Bool = true,
        bookmarkScope: RuntimeBookmarkScope? = nil,
    ) {
        // A file, frameworks loaded into an instance, or one of this Mac's
        // on-demand system caches: the work happens in a process of its own
        // from the moment the engine exists.
        let worksInAnotherProcess = switch source {
        case .file, .frameworkInstance, .driverKitCache, .kernelCache, .exclaveKitCache: true
        default: false
        }
        self.init(
            source: source,
            engineID: engineID,
            hostInfo: hostInfo,
            originChain: originChain,
            pushesRuntimeData: pushesRuntimeData,
            bookmarkScope: bookmarkScope,
            imageIndex: .process(),
            forwardsToServiceProcess: worksInAnotherProcess,
        )
    }

    /// The designated initializer: every other one picks where the engine's
    /// images come from and delegates here. `forwardsToServiceProcess`
    /// starts the engine forwarding before any connection exists; see
    /// `init(source:engineID:hostInfo:originChain:pushesRuntimeData:bookmarkScope:)`.
    init(
        source: RuntimeSource,
        engineID: String,
        hostInfo: RuntimeHostInfo,
        originChain: [String],
        pushesRuntimeData: Bool,
        bookmarkScope: RuntimeBookmarkScope?,
        imageIndex: RuntimeImageIndex,
        forwardsToServiceProcess: Bool = false,
    ) {
        self.engineID = engineID
        self.source = source
        self.forwardsToServiceProcess = forwardsToServiceProcess
        // Deriving from `source` covers every kind that already names itself
        // stably. It cannot cover a Bonjour *client*, whose identifier is
        // `{deviceID}-{processIdentifier}` at best and a bare service name at
        // worst, so that one caller passes the scope in.
        self.bookmarkScope = bookmarkScope ?? .recovered(from: source) ?? .legacy(for: source)
        self.hostInfo = hostInfo
        self.originChain = originChain
        self.pushesRuntimeData = pushesRuntimeData
        self.imageCatalog = imageIndex.catalog
        self.objcSectionFactory = imageIndex.objcSectionFactory
        self.swiftSectionFactory = imageIndex.swiftSectionFactory
        self.cPlusPlusSectionFactory = imageIndex.cPlusPlusSectionFactory
        self.relationshipsResolver = imageIndex.relationshipsResolver
        self.typeRelationshipsResolver = imageIndex.typeRelationshipsResolver
        #log(.info, "Initializing RuntimeEngine with source: \(String(describing: source), privacy: .public)")
    }

    /// Connects and reports a failure to the log rather than dropping it.
    ///
    /// `RuntimeEngine.local` kicks off its connection from an unstructured
    /// `Task` that nobody awaits, so a thrown error would have no one to reach.
    /// The logging has to live in an instance method: `#log` expands to a
    /// reference to `Self`, which a stored property initializer cannot make.
    func connectReportingFailure(credential: RuntimeConnectionCredential? = nil) async {
        do {
            try await connect(credential: credential)
        } catch {
            #log(.error, "Local engine failed to connect: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func connect(credential: RuntimeConnectionCredential? = nil) async throws {
        if let role = source.remoteRole {
            stateSubject.send(.connecting)

            switch role {
            case .server:
                #log(.info, "Starting as server")
                connection = try await communicator.connect(to: source, credential: credential) { connection in
                    self.connection = connection
                    self.setupMessageHandlerForServer()
                    self.observeConnectionState(connection)
                }
                #log(.info, "Server connection established")
                if pushesRuntimeData {
                    await observeRuntime()
                }
                stateSubject.send(.connected)
            case .client:
                try await connectAsClient(credential: credential)
            }
        } else if let credential, Self.credentialMovesWorkOutOfProcess(for: source) {
            // `.local` and `.file` are identities, not transports; a
            // credential is the one thing that gives them a connection — to
            // the process that runs this Mac's runtime, or to the one reading
            // the file — and from here on this engine is a client like any
            // other: same handlers, same state observation, same forwarding in
            // `dispatch`. What comes back over that connection is the
            // transport's business, including the service being relaunched or
            // a new instance replacing one that went away: this engine only
            // sees `.disconnected` and then `.connected` again.
            forwardsToServiceProcess = true
            stateSubject.send(.connecting)
            try await connectAsClient(credential: credential)
        } else {
            forwardsToServiceProcess = false
            #log(.debug, "No remote role, observing local runtime")
            await observeRuntime()
            stateSubject.send(.localOnly)
        }
    }

    private func connectAsClient(credential: RuntimeConnectionCredential?) async throws {
        #log(.info, "Starting as client for source: \(String(describing: self.source), privacy: .public)")
        connection = try await communicator.connect(to: source, credential: credential) { connection in
            #log(.debug, category: .engineMirroring, "client connection modifier called for \(String(describing: self.source), privacy: .public), connection state: \(String(describing: connection.state), privacy: .public)")
            self.connection = connection
            self.setupMessageHandlerForClient()
            self.observeConnectionState(connection)
        }
        #log(.info, "Client connected successfully to \(String(describing: self.source), privacy: .public)")
        stateSubject.send(.connected)
    }

    /// Observes the connection state and updates the engine state accordingly.
    private func observeConnectionState(_ connection: any RuntimeConnection) {
        // Serialize state events through one consumer so they are applied in
        // arrival order (see `connectionStateTask`).
        connectionStateTask?.cancel()
        connectionStateContinuation?.finish()

        let (stream, continuation) = AsyncStream<RuntimeConnectionState>.makeStream(bufferingPolicy: .unbounded)
        connectionStateContinuation = continuation
        connectionStateCancellable = connection.statePublisher
            .sink { state in
                continuation.yield(state)
            }
        connectionStateTask = Task { [weak self] in
            for await state in stream {
                await self?.handleConnectionStateChange(state)
            }
        }
    }

    /// Handles connection state changes and updates the engine state.
    private func handleConnectionStateChange(_ connectionState: RuntimeConnectionState) {
        switch connectionState {
        case .connecting:
            #log(.info, "Connection state -> connecting (source: \(String(describing: self.source), privacy: .public))")
            stateSubject.send(.connecting)
        case .connected:
            #log(.info, "Connection state -> connected (source: \(String(describing: self.source), privacy: .public))")
            stateSubject.send(.connected)
            // The first connection, or one that came back — possibly to
            // another process, a relaunched simulator app.
            if forwardsRequests {
                learnServingDyldRootPath()
            }
            // Re-register handlers and push data when server reconnects to a new client
            if needsReregistrationOnConnect, source.remoteRole == .server {
                needsReregistrationOnConnect = false
                #log(.info, "Server reconnected, re-registering handlers and pushing data")
                setupMessageHandlerForServer()
                if pushesRuntimeData {
                    Task { await self.observeRuntime() }
                }
            }
        case .disconnected(let error):
            if let error {
                #log(.error, "Connection state -> disconnected with error: \(error.localizedDescription, privacy: .public) (source: \(String(describing: self.source), privacy: .public))")
            } else {
                #log(.info, "Connection state -> disconnected (source: \(String(describing: self.source), privacy: .public))")
            }
            stateSubject.send(.disconnected(error: error))
            if source.remoteRole == .server {
                needsReregistrationOnConnect = true
            }
        }
    }

    /// Asks the peer for the `DYLD_ROOT_PATH` of the process that owns its
    /// images, so `canonicalImagePath(_:)` keys paths the way that process
    /// does. Only a socket peer is asked; see `asksForServingDyldRootPath(on:)`.
    ///
    /// In the background, not before `.connected` goes out: a peer older than
    /// 2.1.0 never answers a command it does not know, and holding every
    /// connection to one up for the wait would cost more than the moment in
    /// which a path is keyed without the root. Until
    /// `servingDyldRootPathDeadline` runs out, a question that goes unanswered
    /// is waited for and one answered with an error is asked again with a
    /// growing, capped delay: a busy peer answers late, and a proxy answers
    /// with an error until it has installed its command table (see the
    /// constant). A peer that predates the question leaves the root as it is.
    private func learnServingDyldRootPath() {
        guard Self.asksForServingDyldRootPath(on: source), let connection else { return }
        servingDyldRootPathTask?.cancel()
        let servingDyldRootPath = servingDyldRootPath
        servingDyldRootPathTask = Task {
            let deadline = Date().addingTimeInterval(Self.servingDyldRootPathDeadline)
            var retryDelay = Self.servingDyldRootPathInitialRetryDelay
            while !Task.isCancelled {
                let remainingTime = deadline.timeIntervalSinceNow
                guard remainingTime > 0 else { return }
                do {
                    let rootPath: String? = try await connection.sendMessage(
                        name: DyldRootPathCommand.commandName,
                        request: DyldRootPathCommand(),
                        timeout: remainingTime
                    )
                    guard !Task.isCancelled else { return }
                    servingDyldRootPath.update(rootPath)
                    return
                } catch {
                    // Answered with an error, or timed out — and a timeout
                    // has used up the whole deadline, which the guard above
                    // then turns into giving up.
                    let delay = min(retryDelay, max(0, deadline.timeIntervalSinceNow))
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    retryDelay = min(retryDelay * 2, Self.servingDyldRootPathMaximumRetryDelay)
                }
            }
        }
    }

    /// Stops the engine and its connection.
    public func stop() {
        servingDyldRootPathTask?.cancel()
        servingDyldRootPathTask = nil
        connectionStateTask?.cancel()
        connectionStateTask = nil
        connectionStateContinuation?.finish()
        connectionStateContinuation = nil
        connectionStateCancellable?.cancel()
        connectionStateCancellable = nil
        connection?.stop()
        stateSubject.send(.disconnected(error: nil))
        releaseIndexedSections()
        // An owner engine's owners name the engine itself; letting them go
        // keeps a stopped engine from holding itself alive.
        setSharedCacheOwners(nil)
        #log(.info, "RuntimeEngine stopped")
    }

    /// Drops every per-image section this engine indexed, releasing the
    /// declaration graphs (and the `NodeStore`s their definitions reference).
    ///
    /// A stopped engine is normally deallocated right after, which would free
    /// this anyway — but "normally" is doing a lot of work: anything that
    /// outlives the stop while holding the engine (an abandoned probe task, a
    /// suspended request) would otherwise keep the *entire* indexed graph of
    /// every image the user ever opened resident. Releasing explicitly bounds
    /// that damage to the engine object itself. The factories are actors, so
    /// this hops off the synchronous `stop()`; the tasks capture only the
    /// factories, never `self`.
    private func releaseIndexedSections() {
        let swiftSectionFactory = swiftSectionFactory
        let objcSectionFactory = objcSectionFactory
        let cPlusPlusSectionFactory = cPlusPlusSectionFactory
        // The corpus is text printed from those sections; it goes with them.
        let interfaceCorpusStore = interfaceCorpusStore
        Task {
            await interfaceCorpusStore.evictAll()
            await swiftSectionFactory.removeAllSections()
            await objcSectionFactory.removeAllSections()
            await cPlusPlusSectionFactory.removeAllSections()
        }
    }

    /// Drops the image's Swift, Objective-C and C++ sections, so the image is
    /// no longer indexed and its parsed index is freed; a later request for
    /// it builds the sections again, as for an image never indexed.
    ///
    /// The image stays in the process — a system framework cannot be closed —
    /// and so stays in `loadedImagePaths`. Its corpus is not touched: the
    /// corpus is text, which a search reads without the sections. Whether an
    /// image may lose its index is the caller's decision; see
    /// `indexKeepingImagePaths`.
    func removeIndex(ofImageAt path: String) async {
        let imagePath = imageCatalog.canonicalImagePath(path)
        await swiftSectionFactory.removeSection(for: imagePath)
        await objcSectionFactory.removeSection(for: imagePath)
        await cPlusPlusSectionFactory.removeSection(for: imagePath)
        #log(.debug, "Removed the index of: \(imagePath, privacy: .public)")
    }

    /// Defensive backstop for paths that drop an engine without calling `stop()`.
    ///
    /// The primary teardown is the explicit `stop()` above (invoked by
    /// `RuntimeEngineManager.terminateRuntimeEngine`), which releases the socket
    /// deterministically. This `deinit` only covers the case where the last
    /// reference is dropped some other way: a socket-server connection would
    /// otherwise stay bound because its accept loop keeps the connection alive
    /// while parked in `accept()`, so nothing ever calls `shutdown()`/`close()`
    /// on the listening socket. `RuntimeConnection.stop()` is a plain method on a
    /// non-actor object, so it is safe to call from this `nonisolated` deinit.
    deinit {
        connection?.stop()
    }

    private func setupMessageHandlerForServer() {
        #log(.debug, "Setting up server message handlers")
        guard let connection else {
            #log(.default, "Connection is nil when setting up server message handlers")
            return
        }
        // Shared registry — same set of commands that
        // `RuntimeEngineProxyServer.setupRequestHandlers()` installs.
        // Progress-bearing commands (`runtimeObjectsInImage`) are included:
        // `registerProgress` relays their progress pushes automatically, so
        // no server-only override is needed here anymore.
        Self.registerSharedHandlers(on: connection, engine: self, inboundRequests: inboundRequests)

        // Server-only: manager-layer engine list lookup. Not part of the
        // shared registry because `RuntimeEngineProxyServer` runs below the
        // manager and has no engine list of its own.
        setMessageHandlerBinding(forName: .engineList) { _ -> [RuntimeRemoteEngineDescriptor] in
            #log(.debug, category: .engineMirroring, "engineList handler called, provider set: \(RuntimeEngine.engineListProvider != nil, privacy: .public)")
            let result = await RuntimeEngine.engineListProvider?() ?? []
            #log(.debug, category: .engineMirroring, "engineList handler returning \(result.count, privacy: .public) descriptors")
            return result
        }
        #log(.debug, "Server message handlers setup complete")
    }

    private func setupMessageHandlerForClient() {
        #log(.debug, "Setting up client message handlers for source: \(String(describing: self.source), privacy: .public)")
        setMessageHandlerBinding(forName: .imageList) { $0.imageList = $1 }
        setMessageHandlerBinding(forName: .imageNodes) { $0.setImageNodes($1) }
        setMessageHandlerBinding(forName: .dataDidChange) { (engine: RuntimeEngine, change: RuntimeDataChange) in
            engine.dataChangeSubject.send(change)
        }
        setMessageHandlerBinding(forName: .imageDidLoad) { (engine: RuntimeEngine, path: String) in
            engine.imageDidLoadSubject.send(path)
        }
        setMessageHandlerBinding(forName: .progressEvent) { (engine: RuntimeEngine, push: RuntimeEngineProgressPush) in
            await engine.routeProgressPush(push)
        }
        setMessageHandlerBinding(forName: .engineListChanged) { (engine: RuntimeEngine, descriptors: [RuntimeRemoteEngineDescriptor]) in
            #log(.debug, category: .engineMirroring, "engineListChanged received: \(descriptors.count, privacy: .public) descriptors, handler set: \(RuntimeEngine.engineListChangedHandler != nil, privacy: .public)")
            await RuntimeEngine.engineListChangedHandler?(descriptors, engine)
        }
        #log(.debug, "Client message handlers setup complete")
    }

    private func setMessageHandlerBinding<Object: AnyObject, Request: Codable>(forName name: CommandName, of object: Object, to function: @escaping (Object) -> ((Request) async throws -> Void)) {
        guard let connection else {
            #log(.default, "Connection is nil when setting message handler for \(name.commandName, privacy: .public)")
            return
        }
        connection.setMessageHandler(name: name.commandName) { [unowned object] (request: Request) in
            try await function(object)(request)
        }
    }

    private func setMessageHandlerBinding<Object: AnyObject, Request: Codable, Response: Codable>(forName name: CommandName, of object: Object, to function: @escaping (Object) -> ((Request) async throws -> Response)) {
        guard let connection else {
            #log(.default, "Connection is nil when setting message handler for \(name.commandName, privacy: .public)")
            return
        }
        connection.setMessageHandler(name: name.commandName) { [unowned object] (request: Request) -> Response in
            let result = try await function(object)(request)
            return result
        }
    }

    private func setMessageHandlerBinding<Response: Codable>(forName name: CommandName, perform: @escaping (isolated RuntimeEngine, Response) async throws -> Void) {
        guard let connection else {
            #log(.default, "Connection is nil when setting message handler for \(name.commandName, privacy: .public)")
            return
        }
        connection.setMessageHandler(name: name.commandName) { [weak self] (response: Response) in
            guard let self else { return }
            try await perform(self, response)
        }
    }

    private func setMessageHandlerBinding(forName name: CommandName, perform: @escaping (isolated RuntimeEngine) async throws -> Void) {
        guard let connection else {
            #log(.default, "Connection is nil when setting message handler for \(name.commandName, privacy: .public)")
            return
        }
        connection.setMessageHandler(name: name.commandName) { [weak self] in
            guard let self else { return }
            try await perform(self)
        }
    }

    /// Overload for commands with no request body but a response.
    private func setMessageHandlerBinding<Response: Codable>(
        forName name: CommandName,
        respond: @escaping (isolated RuntimeEngine) async throws -> Response,
    ) {
        guard let connection else {
            #log(.default, "Connection is nil when setting message handler for \(name.commandName, privacy: .public)")
            return
        }
        connection.setMessageHandler(name: name.commandName) { [weak self] () -> Response in
            guard let self else { throw RequestError.senderConnectionIsLose }
            return try await respond(self)
        }
    }

    /// Re-reads the image list (and, on request, the image nodes) of the
    /// process that owns the images, then broadcasts a full reload.
    ///
    /// On an engine that forwards requests this is itself forwarded: a client
    /// engine reading *its own* dyld state would overwrite the mirrored image
    /// list with the app's, which is what this method used to do on the Mac
    /// Catalyst engine. A forwarding failure is logged, never thrown — the
    /// callers (background indexing batch endings, the framework picker) are
    /// nudges, not operations with a result.
    public func reloadData(isReloadImageNodes: Bool) async {
        if forwardsRequests {
            do {
                _ = try await dispatch(ReloadDataCommand(isReloadImageNodes: isReloadImageNodes))
            } catch {
                #log(.error, "Forwarded reloadData failed: \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        reloadLocalData(isReloadImageNodes: isReloadImageNodes)
    }

    /// The local arm of `reloadData(isReloadImageNodes:)`: this process's own
    /// dyld state. Only meaningful where the images live.
    func reloadLocalData(isReloadImageNodes: Bool) {
        #log(.info, "Reloading data, isReloadImageNodes=\(isReloadImageNodes, privacy: .public)")
        imageList = imageCatalog.imagePaths()
        #log(.debug, "Loaded \(self.imageList.count, privacy: .public) images")
        if isReloadImageNodes {
            setImageNodes(imageCatalog.rootNodes())
            #log(.debug, "Reloaded image nodes")
        }
        broadcast(.fullReload(isReloadImageNodes: isReloadImageNodes))
        #log(.info, "Data reload complete")
    }

    /// Emit a fine-grained data-change event. On the local arm the event is
    /// pushed directly to `dataChangeSubject`. On a server engine it is also
    /// serialized to the connected client via `.dataDidChange`; for
    /// `.fullReload`, the auxiliary `imageList` / `imageNodes` state is
    /// re-synced first so the client's mirrored view stays consistent.
    func broadcast(_ change: RuntimeDataChange) {
        Task {
            guard let role = source.remoteRole, role.isServer, let connection else {
                #log(.debug, "No remote connection, sending local data change \(String(describing: change), privacy: .public)")
                dataChangeSubject.send(change)
                return
            }
            #log(.debug, "Sending remote data change \(String(describing: change), privacy: .public)")
            do {
                if case .fullReload(let isReloadImageNodes) = change {
                    try await connection.sendMessage(name: .imageList, request: imageList)
                    if isReloadImageNodes {
                        try await connection.sendMessage(name: .imageNodes, request: imageNodes)
                    }
                }
                try await connection.sendMessage(name: .dataDidChange, request: change)
                #log(.debug, "Remote data change sent successfully")
            } catch {
                #log(.error, "Failed to send remote data change \(String(describing: change), privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func observeRuntime() async {
        #log(.info, "Starting runtime observation")
        imageList = imageCatalog.imagePaths()
        #log(.debug, "Initial image list contains \(self.imageList.count, privacy: .public) images")

        await Task.detached {
            await self.setImageNodes(self.imageCatalog.rootNodes())
        }.value
        #log(.debug, "Image nodes initialized")

        broadcast(.fullReload(isReloadImageNodes: true))
        #log(.info, "Runtime observation started")
    }

    private func setImageNodes(_ imageNodes: [RuntimeImageNode]) {
        self.imageNodesSubject.value = sharingSharedCacheImageRoot(in: imageNodes)
    }

    /// The owners changing can share the shared cache's tree the serving
    /// process sent before they arrived; the nodes are published again only
    /// when they do.
    func shareSharedCacheImageRootInPublishedNodes() {
        let sharedImageNodes = sharingSharedCacheImageRoot(in: imageNodes)
        guard !sharedImageNodes.elementsEqual(imageNodes, by: ===) else { return }
        imageNodesSubject.value = sharedImageNodes
    }

    /// Forwards an `imageDidLoad` event to the connected client when this
    /// engine is acting as a server. On a local-only engine the local subject
    /// has already been signaled by the caller, so this is a no-op.
    private func sendRemoteImageDidLoadIfNeeded(path: String) {
        guard let role = source.remoteRole, role.isServer, let connection else { return }
        Task {
            do {
                try await connection.sendMessage(name: .imageDidLoad, request: path)
                #log(.debug, "Remote imageDidLoad sent for path: \(path, privacy: .public)")
            } catch {
                #log(.error, "Failed to send remote imageDidLoad for path: \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func _objects(in image: String, includesCPlusPlusObjects: Bool = false, includesCPlusPlusClassTemplates: Bool = false) async throws -> [RuntimeObject] {
        #log(.debug, "Getting objects in image: \(image, privacy: .public)")
        let image = imageCatalog.canonicalImagePath(image)
        // Before the sections: a search preparation deciding meanwhile
        // whether to remove the image's index sees this request.
        indexKeepingImagePaths.insert(image)
        let (isObjCSectionExisted, objcSection) = try await objcSectionFactory.section(for: image)
        let objcObjects = try await objcSection.allObjects()
        let (isSwiftSectionExisted, swiftSection) = try await swiftSectionFactory.section(for: image)
        let swiftObjects = try await swiftSection.listedObjects()
        if !isObjCSectionExisted || !isSwiftSectionExisted {
            loadedImagePaths.insert(image)
        }
        #log(.debug, "Found \(objcObjects.count, privacy: .public) ObjC and \(swiftObjects.count, privacy: .public) Swift objects")
        guard includesCPlusPlusObjects else { return objcObjects + swiftObjects }
        let cPlusPlusSection = try await cPlusPlusSectionFactory.section(for: image).section
        return await objectsListingCPlusPlusObjects(
            of: cPlusPlusSection,
            objcObjects: objcObjects,
            swiftObjects: swiftObjects,
            inImageAt: image,
            includesClassTemplates: includesCPlusPlusClassTemplates
        )
    }

    /// The objects a request that lists C++ objects gets: the records of the
    /// image's Objective-C type encodings claimed by `cPlusPlusSection` first
    /// (`RuntimeEngine+EncodedRecords.swift`), and left out of the C list.
    private func objectsListingCPlusPlusObjects(
        of cPlusPlusSection: any RuntimeCPlusPlusSectioning,
        objcObjects: [RuntimeObject],
        swiftObjects: [RuntimeObject],
        inImageAt image: String,
        includesClassTemplates: Bool
    ) async -> [RuntimeObject] {
        await adoptEncodedRecordsIfPossible(forImageAt: image)
        let cPlusPlusObjects = await cPlusPlusSection.allObjects()
        let listedObjCObjects = await removingClaimedRecords(from: objcObjects, inImageAt: image)
        return listedObjCObjects + swiftObjects + Self.listedCPlusPlusObjects(cPlusPlusObjects, includesClassTemplates: includesClassTemplates)
    }

    /// A C++ section's objects as a request lists them: as they are for a
    /// requester that knows class template nodes, and with each node replaced
    /// by its specializations for one that does not
    /// (`ObjectsInImageCommand.includesCPlusPlusClassTemplates`).
    private static func listedCPlusPlusObjects(_ objects: [RuntimeObject], includesClassTemplates: Bool) -> [RuntimeObject] {
        guard !includesClassTemplates else { return objects }
        return objects.flatMap(\.replacingCPlusPlusClassTemplatesWithSpecializations).sorted()
    }

    /// `resolvesReferencesAcrossImages` off answers from the object's own
    /// image only; see `InterfaceCommand.resolvesReferencesAcrossImages`.
    /// `answersClaimedRecordsWithCPlusPlusClasses` on answers a C struct or
    /// union the image's C++ section claimed with that C++ object; see
    /// `InterfaceCommand.answersClaimedRecordsWithCPlusPlusClasses`.
    func _interface(
        for name: RuntimeObject,
        options: RuntimeObjectInterface.GenerationOptions,
        resolvesReferencesAcrossImages: Bool = true,
        answersClaimedRecordsWithCPlusPlusClasses: Bool = false
    ) async throws -> RuntimeObjectInterface? {
        let rawInterface: RuntimeObjectInterface?

        switch name.kind {
        case .swift:
            if let swiftSection = await swiftSectionFactory.existingSection(for: name.imagePath) {
                if let interface = try? await swiftSection.interface(for: name, options: options) {
                    return interface
                }
            }
            guard resolvesReferencesAcrossImages else { return nil }
            // The clicked type reference is not defined in the document's own
            // image (a stdlib / cross-framework / ObjC-imported reference). Its
            // mangled name still identifies the target uniquely, so resolve it
            // against every indexed image before giving up.
            return try await resolveSwiftReferenceInterface(mangledName: name.name, options: options)
        case .c,
             .objc:
            // For a requester that asks so, a struct or union the image's
            // C++ section claimed, or a class the encodings only point to,
            // opens as that C++ object (`RuntimeEngine+EncodedRecords.swift`),
            // in either language: a C record has no Swift interface of its own.
            if answersClaimedRecordsWithCPlusPlusClasses,
               let cPlusPlusObject = await cPlusPlusObject(answering: name),
               let cPlusPlusSection = await cPlusPlusSectionFactory.existingSection(for: imageCatalog.canonicalImagePath(name.imagePath)),
               let interface = try? await cPlusPlusInterface(of: cPlusPlusObject, in: cPlusPlusSection, options: options) {
                return interface
            }
            if options.interfaceLanguage == .swift {
                return try await importedSwiftInterface(for: name, options: options, resolvesReferencesAcrossImages: resolvesReferencesAcrossImages)
            }
            if let objcSection = await objcSectionFactory.existingSection(for: name.imagePath),
               let interface = try? await objcHeaderInterface(of: name, in: objcSection, options: options) {
                return interface
            } else if !resolvesReferencesAcrossImages {
                rawInterface = nil
            } else {
                switch name.kind {
                case .objc(.type(let kind)):
                    let definingSection: (any RuntimeObjCSectioning)? = switch kind {
                    case .class: try? await objcSectionFactory.section(for: .class(name.name))
                    case .protocol: try? await objcSectionFactory.section(for: .protocol(name.name))
                    }
                    guard let definingSection else { return nil }
                    return try? await objcHeaderInterface(of: name, in: definingSection, options: options)
                default:
                    rawInterface = nil
                }
            }
        case .cPlusPlus:
            if let section = try? await cPlusPlusSectionFactory.section(for: imageCatalog.canonicalImagePath(name.imagePath)).section,
               let interface = try? await cPlusPlusInterface(of: name, in: section, options: options) {
                return interface
            }
            if resolvesReferencesAcrossImages, let interface = await cPlusPlusInterfaceInDefiningImage(of: name, options: options) {
                return interface
            }
            // No C++ section knows the name: on a C++ page it may come from
            // the data members, which the Objective-C section prints.
            guard let counterpart = objectiveCCounterpart(ofUnresolved: name) else { return nil }
            return try? await _interface(
                for: counterpart,
                options: options,
                resolvesReferencesAcrossImages: resolvesReferencesAcrossImages,
                answersClaimedRecordsWithCPlusPlusClasses: answersClaimedRecordsWithCPlusPlusClasses
            )
        }

        return rawInterface
    }

    /// Resolves the C++ section defining `className` outside `excludingImagePath`,
    /// preferring an explicit cross-image `installName` (such as `"com.apple.kernel"`),
    /// then exported `__ZTI*` typeinfo lookup, then non-RTTI catalog lookup.
    private func resolveDefiningCPlusPlusSection(
        forClassNamed className: String,
        mangledTypeName: String?,
        installName: String?,
        excludingImagePath: String? = nil
    ) async -> (any RuntimeCPlusPlusSectioning)? {
        if let installName, !installName.isEmpty {
            let candidatePath = imageCatalog.canonicalImagePath(installName)
            if candidatePath != excludingImagePath,
               let section = try? await cPlusPlusSectionFactory.section(for: candidatePath).section,
               await section.object(named: className) != nil {
                return section
            }
        }
        if let mangledTypeName, !mangledTypeName.isEmpty,
           let section = try? await cPlusPlusSectionFactory.section(definingClassWithMangledTypeName: mangledTypeName),
           section.imagePath != excludingImagePath,
           await section.object(named: className) != nil {
            return section
        }
        if let section = try? await cPlusPlusSectionFactory.section(definingClassNamed: className),
           section.imagePath != excludingImagePath,
           await section.object(named: className) != nil {
            return section
        }
        return nil
    }

    /// The interface of a C++ class `object` names that its own image does not
    /// define: a base of one of the image's classes, printed by the section of
    /// the image that defines it (by explicit `installName`, exported typeinfo,
    /// or non-RTTI kernelcache lookup).
    private func cPlusPlusInterfaceInDefiningImage(of object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions) async -> RuntimeObjectInterface? {
        guard let referringSection = await cPlusPlusSectionFactory.existingSection(for: imageCatalog.canonicalImagePath(object.imagePath)) else {
            return nil
        }
        let installName = await referringSection.definingImagePath(ofBaseNamed: object.name)
        let mangledTypeName = await referringSection.mangledTypeName(ofBaseNamed: object.name)
        guard installName != nil || mangledTypeName != nil else { return nil }
        guard let definingSection = await resolveDefiningCPlusPlusSection(
            forClassNamed: object.name,
            mangledTypeName: mangledTypeName,
            installName: installName,
            excludingImagePath: referringSection.imagePath
        ) else {
            return nil
        }
        return try? await cPlusPlusInterface(of: object, in: definingSection, options: options)
    }

    /// The primary bases of the C++ class `object`, nearest first: each level
    /// the first direct base that is not virtual and sits at offset zero,
    /// followed into the defining image when the class's own image does not
    /// define it. A level no image this engine reads defines carries its name
    /// only and ends the chain.
    func cPlusPlusPrimaryBaseChain(of object: RuntimeObject) async -> [(qualifiedName: String, object: RuntimeObject?)] {
        guard case .cPlusPlus(.class) = object.kind else { return [] }
        var chain: [(qualifiedName: String, object: RuntimeObject?)] = []
        var section: (any RuntimeCPlusPlusSectioning)? = try? await cPlusPlusSectionFactory.section(for: imageCatalog.canonicalImagePath(object.imagePath)).section
        var className = object.name
        var visitedNames: Set<String> = [className]
        // Bounded: a damaged image could name a cycle of bases.
        while chain.count < 64, let currentSection = section, let base = await currentSection.primaryBase(ofClassNamed: className) {
            let baseSection: (any RuntimeCPlusPlusSectioning)? = if base.isInSameImage {
                currentSection
            } else {
                await resolveDefiningCPlusPlusSection(
                    forClassNamed: base.qualifiedName,
                    mangledTypeName: base.mangledTypeName,
                    installName: base.installName,
                    excludingImagePath: currentSection.imagePath
                )
            }
            chain.append((base.qualifiedName, await baseSection?.object(named: base.qualifiedName)))
            guard visitedNames.insert(base.qualifiedName).inserted else { break }
            section = baseSection
            className = base.qualifiedName
        }
        return chain
    }

    /// The Objective-C header of `object` as `objcSection` prints it, with what the Swift side of
    /// the section's image shows a class's header to say about Swift imports: `NS_REFINED_FOR_SWIFT`
    /// on a member Swift knows by another name (MachOSwiftSection's evolution proposal
    /// `swift-first-imported-declarations`). A header without the macro is still the header, so a
    /// failure to read them prints it without. The Find corpus prints a class with the same notes
    /// (`InterfaceCorpusPrinting`), which it must for its highlights to land.
    ///
    /// With `marksSwiftNamesFromAPINotes`, the notes the SDK's API notes give the class, protocol or
    /// category join them (`sdkSwiftImportNotes(for:typeIndexPlatformName:waits:)`; proposal
    /// `swift-type-indexing-package` in MachOSwiftSection), the SDK's winning where both say a name.
    private func objcHeaderInterface(of object: RuntimeObject, in objcSection: any RuntimeObjCSectioning, options: RuntimeObjectInterface.GenerationOptions) async throws -> RuntimeObjectInterface {
        var swiftImportNotes = ObjCSwiftImportNotes()
        if case .objc(.type(.class)) = object.kind, let swiftSection = await swiftSectionFactory.existingSection(for: objcSection.imagePath) {
            swiftImportNotes = (try? await swiftSection.objcSwiftImportNotes(for: object)) ?? ObjCSwiftImportNotes()
        }
        if options.marksSwiftNamesFromAPINotes {
            let sdkNotes = await sdkSwiftImportNotes(for: object, typeIndexPlatformName: objcSection.typeIndexPlatformName, waits: options.waitsForTypeIndex)
            swiftImportNotes = swiftImportNotes.merging(sdkNotes)
        }
        return try await objcSection.interface(for: object, using: options.objcHeaderOptions, transformer: options.transformer.objc, marksCommentStructure: options.marksCommentStructure, swiftImportNotes: swiftImportNotes)
    }

    /// An Objective-C object as Swift imports it (`GenerationOptions.interfaceLanguage`), printed by
    /// the Swift section of the image that defines it, which also takes what Swift implements from
    /// that image. A reference into another image is followed as the Objective-C arm follows it.
    /// `nil` for a C struct or union, which Swift imports as no declaration of its own here.
    private func importedSwiftInterface(
        for object: RuntimeObject,
        options: RuntimeObjectInterface.GenerationOptions,
        resolvesReferencesAcrossImages: Bool
    ) async throws -> RuntimeObjectInterface? {
        guard case .objc(let objcKind) = object.kind else { return nil }
        if await objcSectionFactory.existingSection(for: object.imagePath) != nil,
           let swiftSection = await swiftSectionFactory.existingSection(for: object.imagePath) {
            if let interface = try await swiftSection.importedInterface(for: object, options: options) {
                return interface
            }
        }
        guard resolvesReferencesAcrossImages else { return nil }
        let definingImagePath: String? = switch objcKind {
        case .type(.class):
            try? await objcSectionFactory.section(for: .class(object.name))?.imagePath
        case .type(.protocol):
            try? await objcSectionFactory.section(for: .protocol(object.name))?.imagePath
        case .category:
            nil
        }
        guard let definingImagePath, definingImagePath != object.imagePath else { return nil }
        let (_, swiftSection) = try await swiftSectionFactory.section(for: definingImagePath)
        return try await swiftSection.importedInterface(for: object.withImagePath(definingImagePath), options: options)
    }

    /// Resolves a Swift type/protocol reference — identified only by its
    /// mangled name — to the interface of its authoritative definition, no
    /// matter which indexed image owns it. Backs Jump to Definition on a
    /// Swift type token whose defining image differs from the document's.
    ///
    /// Three arms, tried in order:
    /// 1. A Swift nominal type in another indexed image (`indexedType`).
    /// 2. A Swift protocol in another indexed image (`indexedProtocol`).
    /// 3. An Objective-C-imported reference (`__C` module) — routed into the
    ///    ObjC arm so `NSObject`-style references reachable from a Swift
    ///    interface become cross-language jumps.
    ///
    /// Each arm rebuilds the target as its defining section's authoritative
    /// `RuntimeObject` (correct `imagePath` / `displayName` / `kind`) so the
    /// resulting navigation push lands on a real sidebar/tab entry. Returns
    /// `nil` when no indexed image defines the reference — the UI then shows
    /// its "not found" HUD.
    private func resolveSwiftReferenceInterface(mangledName: String, options: RuntimeObjectInterface.GenerationOptions) async throws -> RuntimeObjectInterface? {
        if let definingImagePath = await swiftSectionFactory.imagePath(definingTypeWithCandidateID: mangledName),
           let section = await swiftSectionFactory.existingSection(for: definingImagePath),
           let object = await section.makeRuntimeObject(forMangledTypeName: mangledName) {
            if let interface = try? await section.interface(for: object, options: options) {
                return interface
            }
        }

        if let definingImagePath = await swiftSectionFactory.imagePath(definingProtocolWithCandidateID: mangledName),
           let section = await swiftSectionFactory.existingSection(for: definingImagePath),
           let object = await section.makeRuntimeObject(forMangledProtocolName: mangledName) {
            if let interface = try? await section.interface(for: object, options: options) {
                return interface
            }
        }

        if let objcReference = Self.objcReference(forSwiftMangledName: mangledName) {
            let objcObject = RuntimeObject(name: objcReference.name, displayName: objcReference.name, kind: objcReference.kind, imagePath: "", children: [])
            let definingSection: (any RuntimeObjCSectioning)? = switch objcReference.kind {
            case .objc(.type(.class)): try? await objcSectionFactory.section(for: .class(objcReference.name))
            case .objc(.type(.protocol)): try? await objcSectionFactory.section(for: .protocol(objcReference.name))
            default: nil
            }
            guard let definingSection else { return nil }
            return try? await objcHeaderInterface(of: objcObject, in: definingSection, options: options)
        }

        return nil
    }

    /// Extracts an Objective-C class/protocol reference from a Swift mangled
    /// name whose nominal node lives in the `__C` (Objective-C) module.
    /// Returns `nil` for anything that is not an ObjC-imported class or
    /// protocol — the fallback then declines rather than fabricating a target.
    ///
    /// Demangles transiently: only the identifier text is read out and the
    /// tree is dropped. `demangleAsNode` would intern every node into the
    /// library's global cache, which never evicts, so each click on a type
    /// would leave a whole tree resident for the rest of the process.
    ///
    /// Internal, not private: an engine that borrows shared cache images asks
    /// where such a reference is defined before it asks anyone for its
    /// interface (RuntimeEngine+SharedCacheRelays.swift).
    static func objcReference(forSwiftMangledName mangledName: String) -> (name: String, kind: RuntimeObjectKind)? {
        guard let node = try? demangleAsNodeTransient(mangledName, isType: true),
              let nominal = firstObjCNominalNode(in: node),
              let identifier = nominal.children.first(where: { $0.kind == .identifier })?.text
        else { return nil }
        switch nominal.kind {
        case .protocol:
            return (identifier, .objc(.type(.protocol)))
        case .class:
            return (identifier, .objc(.type(.class)))
        default:
            return nil
        }
    }

    /// Depth-first search for the first nominal node (`class` / `structure` /
    /// `enum` / `protocol` / `typeAlias`) whose module child is the ObjC
    /// module. Used only on the click path, so the linear walk is fine.
    private static func firstObjCNominalNode(in node: Node) -> Node? {
        let nominalKinds: Set<Node.Kind> = [.class, .structure, .enum, .protocol, .typeAlias]
        if nominalKinds.contains(node.kind),
           node.children.first(where: { $0.kind == .module })?.text == objcModule {
            return node
        }
        for child in node.children {
            if let found = firstObjCNominalNode(in: child) {
                return found
            }
        }
        return nil
    }
}

// MARK: - Requests

extension RuntimeEngine {
    public enum EngineError: Swift.Error, LocalizedError {
        case imageNotIndexed(imagePath: String)
        case typeNotGeneric
        case unsupportedGenericParameter(description: String)
        case specializationParameterNotFound(name: String)
        case specializationCandidateNotFound(parameterName: String, candidateDisplayName: String)
        /// Nested specialization for a `.boundGeneric` argument failed.
        /// `parameterName` is the outer parameter that owns the binding;
        /// `underlying` is the inner error's `localizedDescription` so it
        /// can cross the wire without depending on `@_spi(Support)` types.
        case boundGenericInnerFailed(parameterName: String, underlying: String)
        /// The user-selected candidate's defining image is not currently
        /// indexed by the engine that received the request — typically a
        /// cross-image candidate surfaced by the shared sub-indexer
        /// aggregate but not loaded for inspection on this side.
        case unindexedCandidate(displayName: String, imagePath: String)

        public var errorDescription: String? {
            switch self {
            case .imageNotIndexed(let imagePath):
                return "Image is not indexed: \(imagePath)"
            case .typeNotGeneric:
                return "This type is not generic."
            case .unsupportedGenericParameter(let description):
                return description
            case .specializationParameterNotFound(let name):
                return "Specialization parameter not found: \(name)"
            case .specializationCandidateNotFound(let parameterName, let candidateDisplayName):
                return "Candidate '\(candidateDisplayName)' is not available for parameter '\(parameterName)' in this image's index."
            case .boundGenericInnerFailed(let parameterName, let underlying):
                return "Inner specialization for parameter '\(parameterName)' failed: \(underlying)"
            case .unindexedCandidate(let displayName, let imagePath):
                return "Candidate '\(displayName)' is defined in an image that has not been indexed yet (\(imagePath)). Load the image first and retry."
            }
        }
    }

    enum RequestError: Swift.Error {
        case senderConnectionIsLose
    }

    /// Dispatch the request against this engine. On a client engine the call
    /// is serialized and forwarded to the connected server; otherwise the
    /// local `RuntimeEngineCommand.perform(on:)` implementation runs.
    ///
    /// Lives in this file rather than `RuntimeEngineCommand.swift` so it can read
    /// the file-private `connection` directly without widening visibility.
    ///
    /// `public` because a command extension in another module has to be able to
    /// *send* the commands it declares, not only serve them — a module that
    /// could register a handler but not dispatch could only ever be half of a
    /// feature. See ``addCommandExtension(named:install:)``.
    ///
    /// A request about one shared cache image this engine borrows goes to the
    /// image's owner instead, and a request about every image is answered by
    /// this engine and its owners together; see `RuntimeEngine+SharedCache.swift`.
    public func dispatch<Command: RuntimeEngineCommand>(_ command: Command) async throws -> Command.Response {
        if let owner = sharedCacheOwner(forImageAt: command.subjectImagePath) {
            noteBorrowedIndexing(by: command)
            return try await owner.dispatchBorrowedRequest(command)
        }
        if let response = try await spanningResponse(to: command) {
            return response
        }
        return try await dispatchToServingProcess(command)
    }

    /// `dispatch(_:)` without the shared cache owners: the request goes to
    /// the process that serves this engine, whatever image it is about.
    func dispatchToServingProcess<Command: RuntimeEngineCommand>(_ command: Command) async throws -> Command.Response {
        if forwardsRequests {
            guard let connection else { throw RequestError.senderConnectionIsLose }
            return try await connection.sendMessage(name: Command.commandName, request: command)
        }
        return try await command.perform(on: self)
    }

    /// `dispatchToServingProcess(_:)` that stops waiting for the serving peer
    /// after `timeout` seconds, for a question a peer built before it never
    /// answers: over XPC a command the peer has no handler for is dropped,
    /// not answered. The timeout is the connection's own, so the wait ends
    /// whether or not the transport honours cancellation.
    func dispatchToServingProcess<Command: RuntimeEngineCommand>(_ command: Command, timeout: TimeInterval) async throws -> Command.Response {
        if forwardsRequests {
            guard let connection else { throw RequestError.senderConnectionIsLose }
            return try await connection.sendMessage(name: Command.commandName, request: command, timeout: timeout)
        }
        return try await command.perform(on: self)
    }

    /// Progress-request overload of `dispatch(_:)` with no progress listener.
    /// Exists so plain call sites stay wire-correct: a progress request must
    /// always ship the `RuntimeEngineProgressEnvelope` (here with a `nil`
    /// token) because the peer's handler decodes the envelope, not the bare
    /// request. Being more constrained than the base overload, Swift selects
    /// this one automatically for any `RuntimeEngineProgressCommand` conformer.
    public func dispatch<Command: RuntimeEngineProgressCommand>(_ command: Command) async throws -> Command.Response {
        try await dispatch(command, onProgress: nil)
    }

    /// Dispatch a progress-reporting request.
    ///
    /// Mirrors `dispatch(_:)` with a progress side channel. On a client engine
    /// the request is wrapped in a `RuntimeEngineProgressEnvelope` carrying a
    /// freshly minted token; the peer echoes that token on every
    /// `progressEvent` push, and `routeProgressPush` forwards the decoded
    /// payloads to `onProgress` until the response resolves. Locally the
    /// request's `perform(on:reportProgress:)` runs with `onProgress` wired
    /// straight through. Passing `nil` skips all progress machinery on both
    /// sides. A command type that cancels across connections is forwarded by
    /// `forwardWithdrawably(_:onProgress:over:)` instead.
    public func dispatch<Command: RuntimeEngineProgressCommand>(
        _ command: Command,
        onProgress: (@Sendable (Command.Progress) async -> Void)?
    ) async throws -> Command.Response {
        if let owner = sharedCacheOwner(forImageAt: command.subjectImagePath) {
            noteBorrowedIndexing(by: command)
            return try await owner.dispatchBorrowedRequest(command, onProgress: onProgress)
        }
        if let response = try await spanningResponse(to: command, onProgress: onProgress) {
            return response
        }
        return try await dispatchToServingProcess(command, onProgress: onProgress)
    }

    /// `dispatch(_:onProgress:)` without the shared cache owners.
    func dispatchToServingProcess<Command: RuntimeEngineProgressCommand>(
        _ command: Command,
        onProgress: (@Sendable (Command.Progress) async -> Void)?
    ) async throws -> Command.Response {
        if forwardsRequests {
            guard let connection else { throw RequestError.senderConnectionIsLose }
            if Command.cancelsAcrossConnections {
                return try await forwardWithdrawably(command, onProgress: onProgress, over: connection)
            }
            guard let onProgress else {
                return try await connection.sendMessage(
                    name: Command.commandName,
                    request: RuntimeEngineProgressEnvelope(progressToken: nil, request: command, requestIdentifier: nil)
                )
            }
            let token = UUID().uuidString
            progressRoutes[token] = { payload in
                guard let progress = try? JSONDecoder().decode(Command.Progress.self, from: payload) else { return }
                await onProgress(progress)
            }
            defer { progressRoutes.removeValue(forKey: token) }
            return try await connection.sendMessage(
                name: Command.commandName,
                request: RuntimeEngineProgressEnvelope(progressToken: token, request: command, requestIdentifier: nil)
            )
        }
        return try await command.perform(on: self, reportProgress: onProgress ?? { _ in })
    }

    /// Forwards a request its caller can withdraw from the serving peer.
    ///
    /// The envelope names the round trip with an identifier of its own.
    /// Cancelling the caller returns it at once with `CancellationError`,
    /// drops every push that lands afterwards, and sends the peer a
    /// `cancelRequest` naming that identifier, which cancels the task serving
    /// the request there — and, on a peer that forwards in turn, its own
    /// forwarded request upstream. Whatever failure comes back to a caller
    /// that has been cancelled is reported as that cancellation: the peer's
    /// own `CancellationError` crosses the connection as a description only.
    private func forwardWithdrawably<Command: RuntimeEngineProgressCommand>(
        _ command: Command,
        onProgress: (@Sendable (Command.Progress) async -> Void)?,
        over connection: any RuntimeConnection
    ) async throws -> Command.Response {
        try Task.checkCancellation()
        let requestIdentifier = UUID().uuidString
        let forwardedRequest = RuntimeEngineForwardedRequest<Command.Response>()
        var progressToken: String?
        if let onProgress {
            let token = UUID().uuidString
            progressRoutes[token] = { payload in
                // A push that lands after the caller gave up belongs to work
                // nobody waits for any more, whatever the peer's version.
                guard !forwardedRequest.isCancelled,
                      let progress = try? JSONDecoder().decode(Command.Progress.self, from: payload)
                else { return }
                await onProgress(progress)
            }
            progressToken = token
        }
        defer {
            if let progressToken {
                progressRoutes.removeValue(forKey: progressToken)
            }
        }
        let envelope = RuntimeEngineProgressEnvelope(progressToken: progressToken, request: command, requestIdentifier: requestIdentifier)
        do {
            return try await withTaskCancellationHandler {
                try await forwardedRequest.response {
                    try await connection.sendMessage(name: Command.commandName, request: envelope)
                }
            } onCancel: {
                guard forwardedRequest.cancel() else { return }
                Task {
                    try? await connection.sendMessage(
                        name: CommandName.cancelRequest.commandName,
                        request: RuntimeEngineRequestCancellation(requestIdentifier: requestIdentifier)
                    )
                }
            }
        } catch _ where Task.isCancelled {
            throw CancellationError()
        }
    }

    /// Routes an inbound `progressEvent` push to the in-flight `dispatch`
    /// call it belongs to. Unknown tokens are dropped silently — the request
    /// already completed, or the push raced its own response. Awaiting the
    /// route inline (rather than detaching a `Task`) preserves push ordering:
    /// fire-and-forget handlers run on the message channel's serial tail.
    func routeProgressPush(_ push: RuntimeEngineProgressPush) async {
        guard let route = progressRoutes[push.token] else { return }
        await route(push.payload)
    }

    /// Whether the process that serves this engine has the image loaded — or,
    /// for a shared cache image this engine borrows, whether an owner loaded
    /// it for this engine. A borrowed image's loaded state otherwise follows
    /// the serving process: the target of an attached process decides which
    /// of the cache's images it shows as loaded, and its owner only answers
    /// for their data.
    public func isImageLoaded(path: String) async throws -> Bool {
        if sharedCacheOwner(forImageAt: path) != nil, borrowedLoadedImagePaths.contains(canonicalImagePath(path)) {
            return true
        }
        return try await dispatch(IsImageLoadedCommand(path: path))
    }

    func _isImageLoaded(path: String) -> Bool {
        imageList.contains(imageCatalog.canonicalImagePath(path))
    }

    /// Loads the image and builds its sections, in the process that serves
    /// this engine — or, for a shared cache image this engine borrows, in its
    /// owner's, which leaves the serving process untouched.
    public func loadImage(at path: String) async throws {
        try await performingForegroundLoad {
            _ = try await dispatch(LoadImageCommand(path: path))
        }
        noteBorrowedLoad(ofImageAt: path)
        imageDidIndexSubject.send(path)
    }

    /// `loadImage(at:)` that reports the indexing it performs.
    ///
    /// Loading is not just `dlopen`: it also builds the image's ObjC and
    /// Swift sections, which for a large framework is by far the longest step
    /// and the same work the sidebar shows a progress bar for. `onProgress`
    /// receives the section factories' phase-by-phase counts, so a caller
    /// that loads an image before working on it (batch export) can show that
    /// progress instead of appearing idle until the index is built.
    public func loadImage(
        at path: String,
        onProgress: @escaping @Sendable (RuntimeObjectsLoadingProgress) async -> Void
    ) async throws {
        try await performingForegroundLoad {
            _ = try await dispatch(LoadImageWithProgressCommand(path: path), onProgress: onProgress)
        }
        noteBorrowedLoad(ofImageAt: path)
        imageDidIndexSubject.send(path)
    }

    /// Local implementation of `loadImage(at:)`. Canonicalizes on entry so
    /// internal storage (loadedImagePaths, section factory caches) stays
    /// symmetric with reader-side lookups (isImageLoaded, isImageIndexed,
    /// _objects), all of which patch first. On macOS this is identity; on iOS
    /// Simulator it applies DYLD_ROOT_PATH so dyld's own image-name reports
    /// match. patchImagePathForDyld is idempotent — re-patching an already
    /// patched path is safe.
    ///
    /// `progressContinuation` is handed to both section factories, which
    /// report their indexing phases through it while they build a section
    /// that is not cached yet.
    func _loadImage(at path: String, progressContinuation: LoadingEventContinuation? = nil) async throws {
        let canonical = imageCatalog.canonicalImagePath(path)
        // Before the sections, as in `_objects(in:)`.
        indexKeepingImagePaths.insert(canonical)
        do {
            try imageCatalog.prepareImage(at: canonical)
        } catch {
            // A catalog that lists a refused load shows it at once.
            if imageCatalog.rootNodesFollowLoads {
                reloadLocalData(isReloadImageNodes: true)
            }
            throw error
        }
        _ = try await objcSectionFactory.section(for: canonical, progressContinuation: progressContinuation)
        _ = try await swiftSectionFactory.section(for: canonical, progressContinuation: progressContinuation)
        reloadLocalData(isReloadImageNodes: imageCatalog.rootNodesFollowLoads)
        loadedImagePaths.insert(canonical)
        imageDidLoadSubject.send(canonical)
        sendRemoteImageDidLoadIfNeeded(path: canonical)
    }

    /// Local arm of `LoadImageWithProgressCommand`'s progress-bearing
    /// `perform`. See `_objects(in:reportProgress:)` for the bridging.
    func _loadImage(at path: String, reportProgress: @escaping @Sendable (RuntimeObjectsLoadingProgress) async -> Void) async throws {
        try await pumpingIndexingProgress(to: reportProgress) { continuation in
            try await _loadImage(at: path, progressContinuation: continuation)
        }
    }

    /// The path of the image that defines an Objective-C class or protocol
    /// named by `name`, as the runtime of the serving process finds it —
    /// without indexing anything. `nil` for any other object, for a name the
    /// runtime does not know, and from a peer that predates the answer: the
    /// command is as old as the engine, but its local arm used to answer
    /// `nil` always.
    public func imageName(ofObjectName name: RuntimeObject) async throws -> String? {
        try await dispatch(ImageNameOfObjectCommand(object: name))
    }

    func _imageName(ofObjectName object: RuntimeObject) async -> String? {
        let objcName: RuntimeObjCName
        switch object.kind {
        case .objc(.type(.class)):
            objcName = .class(object.name)
        case .objc(.type(.protocol)):
            objcName = .protocol(object.name)
        default:
            return nil
        }
        return await imageCatalog.image(definingObjCType: objcName)?.imagePath
    }

    /// The interface of `object` — or of the type it refers to — with the
    /// Generation Options in `options`. On an engine that borrows shared
    /// cache images, an object of a borrowed image is its owner's to print,
    /// and a reference the engine's own images cannot resolve is looked up
    /// by the owners too (`interfaceAcrossOwners(for:options:participants:)`).
    ///
    /// `answersClaimedRecordsWithCPlusPlusClasses` answers a C struct or union
    /// its image's C++ section claimed with the page of that C++ object
    /// (`InterfaceCommand.answersClaimedRecordsWithCPlusPlusClasses`): the
    /// content pane asks so, exports, MCP and the command-line tool do not.
    public func interface(
        for object: RuntimeObject,
        options: RuntimeObjectInterface.GenerationOptions,
        answersClaimedRecordsWithCPlusPlusClasses: Bool = false
    ) async throws -> RuntimeObjectInterface? {
        if sharedCacheOwner(forImageAt: object.imagePath) == nil, let participants = spanningParticipants() {
            return try await interfaceAcrossOwners(
                for: object,
                options: options,
                participants: participants,
                answersClaimedRecordsWithCPlusPlusClasses: answersClaimedRecordsWithCPlusPlusClasses
            )
        }
        return try await dispatch(Self.interfaceCommand(
            for: object,
            options: options,
            answersClaimedRecordsWithCPlusPlusClasses: answersClaimedRecordsWithCPlusPlusClasses
        )).interface
    }

    /// The objects of the image at `image`, Objective-C then Swift — and its
    /// C++ classes and namespaces after them when `includesCPlusPlusObjects`
    /// is true, the specializations of each class template gathered under a
    /// `.cPlusPlus(.classTemplate)` object. A peer of a build before C++
    /// objects answers that request with Objective-C and Swift objects only,
    /// and one of a build before class template nodes with the
    /// specializations where the node would be.
    public func objects(in image: String, includesCPlusPlusObjects: Bool = false) async throws -> [RuntimeObject] {
        try await foregroundObjects(in: image, includesCPlusPlusObjects: includesCPlusPlusObjects, onProgress: nil)
    }

    /// `objects(in:includesCPlusPlusObjects:)` with the indexing progress.
    public func objectsWithProgress(in image: String, includesCPlusPlusObjects: Bool = false) -> AsyncThrowingStream<RuntimeObjectsLoadingEvent, Swift.Error> {
        AsyncThrowingStream { continuation in
            Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                do {
                    let objects = try await foregroundObjects(in: image, includesCPlusPlusObjects: includesCPlusPlusObjects) { progress in
                        continuation.yield(.progress(progress))
                    }
                    continuation.yield(.completed(objects))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func foregroundObjects(
        in image: String,
        includesCPlusPlusObjects: Bool,
        onProgress: (@Sendable (RuntimeObjectsLoadingProgress) async -> Void)?
    ) async throws -> [RuntimeObject] {
        try await loadBorrowedImageIfNeeded(at: image, onProgress: onProgress)
        let objects = try await performingForegroundLoad {
            try await dispatch(ObjectsInImageCommand(image: image, includesCPlusPlusObjects: includesCPlusPlusObjects), onProgress: onProgress)
        }
        imageDidIndexSubject.send(image)
        return objects
    }

    /// Runs one image load made for the user, holding back new background
    /// indexing work until it ends.
    ///
    /// Several image builds in one process slow each other down — for a large
    /// framework, enough that the image being opened takes about as long as
    /// the whole background batch — and QoS cannot help, because they contend
    /// over structures the process shares, not over CPU cores (proposal
    /// background-indexing-yields-to-foreground). Builds the background
    /// indexer already started are left to finish.
    ///
    /// Internal, not private: an owner holds its own background indexing back
    /// for a load a borrowing engine hands it (RuntimeEngine+SharedCache.swift).
    func performingForegroundLoad<Result>(_ load: () async throws -> Result) async throws -> Result {
        await backgroundIndexingManager.foregroundLoadDidBegin()
        do {
            let result = try await load()
            await backgroundIndexingManager.foregroundLoadDidEnd()
            return result
        } catch {
            await backgroundIndexingManager.foregroundLoadDidEnd()
            throw error
        }
    }

    /// Local arm of `ObjectsInImageCommand`'s progress-bearing `perform`.
    func _objects(
        in image: String,
        includesCPlusPlusObjects: Bool = false,
        includesCPlusPlusClassTemplates: Bool = false,
        reportProgress: @escaping @Sendable (RuntimeObjectsLoadingProgress) async -> Void
    ) async throws -> [RuntimeObject] {
        try await pumpingIndexingProgress(to: reportProgress) { continuation in
            try await _localObjectsWithProgress(
                in: image,
                includesCPlusPlusObjects: includesCPlusPlusObjects,
                includesCPlusPlusClassTemplates: includesCPlusPlusClassTemplates,
                continuation: continuation
            )
        }
    }

    /// Bridges the continuation-based indexing internals (section factories
    /// take a `LoadingEventContinuation`) to the closure-based
    /// `RuntimeEngineProgressCommand` reporting surface. The pump task awaits
    /// `reportProgress` per event, preserving order; it is drained before
    /// returning so no progress event can trail the response on the wire.
    private func pumpingIndexingProgress<Result>(
        to reportProgress: @escaping @Sendable (RuntimeObjectsLoadingProgress) async -> Void,
        _ body: (LoadingEventContinuation) async throws -> Result
    ) async throws -> Result {
        let (stream, continuation) = AsyncThrowingStream<RuntimeObjectsLoadingEvent, Swift.Error>.makeStream()
        let pump = Task {
            for try await event in stream {
                if case .progress(let progress) = event {
                    await reportProgress(progress)
                }
            }
        }
        do {
            let result = try await body(continuation)
            continuation.finish()
            _ = await pump.result
            return result
        } catch {
            continuation.finish()
            _ = await pump.result
            throw error
        }
    }

    private func _localObjectsWithProgress(
        in image: String,
        includesCPlusPlusObjects: Bool,
        includesCPlusPlusClassTemplates: Bool,
        continuation: AsyncThrowingStream<RuntimeObjectsLoadingEvent, Swift.Error>.Continuation,
    ) async throws -> [RuntimeObject] {
        #log(.debug, "Getting objects with progress in image: \(image, privacy: .public)")
        let image = imageCatalog.canonicalImagePath(image)
        // Before the sections, as in `_objects(in:)`.
        indexKeepingImagePaths.insert(image)
        let (isObjCSectionExisted, objcSection) = try await objcSectionFactory.section(for: image, progressContinuation: continuation)
        let objcObjects = try await objcSection.allObjects()
        let (isSwiftSectionExisted, swiftSection) = try await swiftSectionFactory.section(for: image, progressContinuation: continuation)
        let swiftObjects = try await swiftSection.listedObjects()
        if !isObjCSectionExisted || !isSwiftSectionExisted {
            loadedImagePaths.insert(image)
        }
        #log(.debug, "Found \(objcObjects.count, privacy: .public) ObjC and \(swiftObjects.count, privacy: .public) Swift objects with progress")
        guard includesCPlusPlusObjects else { return objcObjects + swiftObjects }
        // Its progress phases go only to a request that asked for C++
        // objects, which a peer of an earlier build never sends.
        let cPlusPlusSection = try await cPlusPlusSectionFactory.section(for: image, progressContinuation: continuation).section
        return await objectsListingCPlusPlusObjects(
            of: cPlusPlusSection,
            objcObjects: objcObjects,
            swiftObjects: swiftObjects,
            inImageAt: image,
            includesClassTemplates: includesCPlusPlusClassTemplates
        )
    }

    /// The names of a class and of its superclasses, nearest first. The class
    /// goes by its own name, a Swift one without its module; the superclasses
    /// by the names `superclassChain(for:)` lists. Empty for anything but a
    /// class, and for a class of an image that is not indexed.
    ///
    /// On an engine that borrows shared cache images the serving process has a
    /// name for each level it can read and no more, so the superclasses are
    /// taken from the chain the owners complete, and the owner indexes an image
    /// for it as for `superclassChain(for:)`. When the chain cannot be had — a
    /// peer older than its command — the serving process's names stand.
    public func hierarchy(for object: RuntimeObject) async throws -> [String] {
        let servedNames = try await dispatch(HierarchyCommand(object: object))
        guard let className = servedNames.first, let participants = participantsCompletingSuperclassChain(of: object) else { return servedNames }
        do {
            return [className] + (try await superclassChainAcrossOwners(for: object, participants: participants)).map(\.name)
        } catch {
            try Task.checkCancellation()
            return servedNames
        }
    }

    func _hierarchy(for object: RuntimeObject) async throws -> [String] {
        let className: String?
        switch object.kind {
        case .cPlusPlus(.class):
            // Like the other two, the names start with the class itself.
            return [object.name] + (await cPlusPlusPrimaryBaseChain(of: object)).map(\.qualifiedName)
        case .objc(.type(.class)):
            className = await objcSectionFactory.existingSection(for: object.imagePath)?.makeRuntimeObject(forClassName: object.name)?.name
        case .swift(.type(.class)):
            className = try await swiftSectionFactory.existingSection(for: object.imagePath)?.descriptorName(ofClassNamed: object.name)
        case .c, .cPlusPlus, .objc, .swift:
            return []
        }
        guard let className else { return [] }
        return [className] + (try await typeRelationshipsResolver.superclassChain(of: object)).map(\.name)
    }

    /// `object`'s superclasses as runtime objects, nearest first: what the
    /// Inspector's class hierarchy lists below the class itself. Each level is
    /// found the way the Find navigator's Ancestor Types finds its superclass
    /// levels, across every indexed image and across the language boundary; a
    /// level no indexed image defines carries its name only and ends the chain.
    /// Indexes nothing to answer — except on an engine that borrows shared
    /// cache images, whose owner indexes the image defining the first
    /// superclass the engine's own images do not define, when it has not yet
    /// (`superclassChainAcrossOwners(for:participants:)`).
    ///
    /// A peer older than this command has no handler for it — over a socket it
    /// answers with `RuntimeNetworkRequestError.isUnknownCommand` — and only
    /// the names `hierarchy(for:)` returns to offer.
    public func superclassChain(for object: RuntimeObject) async throws -> [RuntimeRelationshipNode] {
        if let participants = participantsCompletingSuperclassChain(of: object) {
            return try await superclassChainAcrossOwners(for: object, participants: participants)
        }
        return try await dispatch(SuperclassChainCommand(object: object))
    }

    /// The engines that answer for `object`'s superclasses together, when it is
    /// a class of one of this engine's own images and some superclass may be of
    /// an image it borrows; `nil` when one engine answers alone.
    ///
    /// A C++ class's chain is answered where its image is read, and never across
    /// owners: no C++ base of one image is looked for in another engine's
    /// images.
    private func participantsCompletingSuperclassChain(of object: RuntimeObject) -> [RuntimeSharedCacheParticipant]? {
        guard !object.kind.isCPlusPlus, sharedCacheOwner(forImageAt: object.imagePath) == nil else { return nil }
        return spanningParticipants()
    }

    func _superclassChain(for object: RuntimeObject) async throws -> [RuntimeRelationshipNode] {
        if object.kind.isCPlusPlus {
            return await cPlusPlusPrimaryBaseChain(of: object).map { level in
                RuntimeRelationshipNode(name: level.object?.displayName ?? level.qualifiedName, typeKind: .class, object: level.object, children: [])
            }
        }
        return try await typeRelationshipsResolver.superclassChain(of: object)
    }

    /// The protocols `object` refines, each with the protocols it refines in
    /// turn underneath: what the Inspector's hierarchy lists below a protocol,
    /// the tree the Find navigator's Ancestor Types shows for it, Objective-C
    /// and Swift alike. A protocol no indexed image defines is a node with its
    /// name only. Indexes nothing to answer; empty for anything that is not a
    /// protocol. A peer older than this command has no handler for it.
    public func refinedProtocolTree(for object: RuntimeObject) async throws -> [RuntimeRelationshipNode] {
        if sharedCacheOwner(forImageAt: object.imagePath) == nil, let participants = spanningParticipants() {
            return try await refinedProtocolTreeAcrossOwners(for: object, participants: participants)
        }
        return try await dispatch(RefinedProtocolTreeCommand(object: object))
    }

    func _refinedProtocolTree(for object: RuntimeObject) async throws -> [RuntimeRelationshipNode] {
        try await typeRelationshipsResolver.refinedProtocolTree(of: object)
    }

    /// Cross-image relationships for an inspectable target: every direct
    /// subclass (for classes) or conforming type (for protocols), unioned
    /// across all indexed images.
    ///
    /// The answer comes from `RuntimeRelationshipsResolver`, out of the
    /// relationship graph the section factories keep; this method keeps only
    /// the thin local/remote dispatch. The remote arm forwards the query to the
    /// connected server.
    public func relationships(for object: RuntimeObject) async throws -> RuntimeRelationships {
        try await dispatch(RelationshipsCommand(object: object))
    }

    func _relationships(for object: RuntimeObject) async -> RuntimeRelationships {
        if case .cPlusPlus(let cPlusPlusKind) = object.kind {
            guard cPlusPlusKind == .class else {
                return RuntimeRelationships(subclasses: [], conformingTypes: [])
            }
            let canonicalPath = imageCatalog.canonicalImagePath(object.imagePath)
            var seenKeys: Set<RuntimeObjectKey> = []
            var subclasses: [RuntimeObject] = []
            if let ownSection = await cPlusPlusSectionFactory.existingSection(for: canonicalPath) {
                for subclass in await ownSection.derivedClasses(of: object) where seenKeys.insert(subclass.key).inserted {
                    subclasses.append(subclass)
                }
            }
            for otherSection in await cPlusPlusSectionFactory.existingSections() where otherSection.imagePath != canonicalPath {
                for derived in await otherSection.externalDirectDerivedClasses(ofClassNamed: object.name) {
                    if let baseInstallName = derived.baseInstallName, !baseInstallName.isEmpty {
                        let canonicalBaseImagePath = imageCatalog.canonicalImagePath(baseInstallName)
                        guard canonicalBaseImagePath == canonicalPath || baseInstallName == object.imagePath else {
                            continue
                        }
                    }
                    if seenKeys.insert(derived.object.key).inserted {
                        subclasses.append(derived.object)
                    }
                }
            }
            subclasses.sort { leftSubclass, rightSubclass in
                if leftSubclass.name != rightSubclass.name {
                    return leftSubclass.name < rightSubclass.name
                }
                return leftSubclass.imagePath < rightSubclass.imagePath
            }
            return RuntimeRelationships(subclasses: subclasses, conformingTypes: [])
        }
        return await relationshipsResolver.relationships(for: object)
    }

    /// The other face of a class or protocol both lists show: the Swift class
    /// of a bridged Objective-C class, the extension implementing an
    /// `@objc @implementation` class, the Objective-C class of either Swift
    /// face, the `@objc` protocol of an Objective-C protocol defined in Swift,
    /// or the Objective-C protocol of that `@objc` protocol — whichever
    /// `object.counterpartKind` names. `nil` when the object has no other face,
    /// or no indexed image holds it.
    ///
    /// The answer is keyed like the sidebar's own entry for it, so pushing it
    /// selects that row. Both faces live in the object's own image, but for
    /// the copy an image holds of another module's Swift protocol, whose Swift
    /// face is in the image that declares it.
    public func counterpart(for object: RuntimeObject) async throws -> RuntimeObject? {
        try await dispatch(CounterpartCommand(object: object))
    }

    func _counterpart(for object: RuntimeObject) async -> RuntimeObject? {
        guard let counterpartKind = object.counterpartKind,
              let swiftSection = await swiftSectionFactory.existingSection(for: object.imagePath)
        else { return nil }
        switch counterpartKind {
        case .swiftClass:
            return await swiftSection.makeRuntimeObject(forObjCRuntimeClassName: object.name)
        case .swiftImplementation:
            return await swiftSection.makeRuntimeObject(forObjCImplementationClassNamed: object.name)
        case .objcClass:
            guard let className = await swiftSection.objcClassName(forCounterpartOf: object),
                  let objcSection = await objcSectionFactory.existingSection(for: object.imagePath)
            else { return nil }
            return await objcSection.makeRuntimeObject(forClassName: className)
        case .swiftProtocol:
            if let swiftFace = await swiftSection.makeRuntimeObject(forObjCRuntimeProtocolName: object.name) {
                return swiftFace
            }
            guard let declaringImagePath = await swiftSectionFactory.imagePath(declaringObjCProtocolNamed: object.name),
                  let declaringSection = await swiftSectionFactory.existingSection(for: declaringImagePath)
            else { return nil }
            return await declaringSection.makeRuntimeObject(forObjCRuntimeProtocolName: object.name)
        case .objcProtocol:
            guard let protocolName = await swiftSection.objcProtocolName(forCounterpartOf: object),
                  let objcSection = await objcSectionFactory.existingSection(for: object.imagePath)
            else { return nil }
            return await objcSection.makeRuntimeObject(forProtocolName: protocolName)
        }
    }

    public func memberAddresses(for object: RuntimeObject, memberName: String?) async throws -> [RuntimeMemberAddress] {
        try await dispatch(MemberAddressesCommand(object: object, memberName: memberName))
    }

    func _memberAddresses(for object: RuntimeObject, memberName: String?) async throws -> [RuntimeMemberAddress] {
        switch object.kind {
        case .swift:
            return try await swiftSectionFactory.existingSection(for: object.imagePath)?.memberAddresses(for: object, memberName: memberName) ?? []
        case .objc:
            return try await objcSectionFactory.existingSection(for: object.imagePath)?.memberAddresses(for: object, memberName: memberName) ?? []
        case .cPlusPlus:
            let canonicalPath = imageCatalog.canonicalImagePath(object.imagePath)
            let section = try await cPlusPlusSectionFactory.section(for: canonicalPath).section
            return await section.memberAddresses(for: object, memberName: memberName)
        default:
            return []
        }
    }

    /// The source file each of `discriminators` was derived from, recovered in the engine's
    /// process from the names `imagePath` declares and remembered per image; a discriminator no
    /// candidate produces is left out, as is every one of an image whose Swift section is not
    /// loaded. A discriminator nothing recovers is the slow one — seconds for SwiftUI in a debug
    /// build — so ask for the ones shown.
    ///
    /// An engine that predates this command does not answer it: the call throws, and the caller
    /// shows the discriminators unrecovered.
    public func privateDeclarationSourceFiles(forDiscriminators discriminators: [String], inImage imagePath: String) async throws -> [String: RuntimePrivateDeclarationSourceFile] {
        try await dispatch(PrivateDeclarationSourceFilesCommand(discriminators: discriminators, imagePath: imagePath))
    }

    func _privateDeclarationSourceFiles(forDiscriminators discriminators: [String], inImage imagePath: String) async -> [String: RuntimePrivateDeclarationSourceFile] {
        guard let swiftSection = await swiftSectionFactory.existingSection(for: imagePath) else { return [:] }
        return await swiftSection.privateDeclarationSourceFiles(forDiscriminators: discriminators)
    }

    /// Asks the connected peer for its shared engine list.
    ///
    /// On macOS the peer answers with a non-empty descriptor list; on platforms without
    /// `RuntimeEngineManager` (iOS, visionOS, etc.) the peer either returns an empty list
    /// or never replies. The default `timeout` of 5 s lets the caller fall through to the
    /// "treat as direct engine" branch instead of hanging forever on a flaky link
    /// (e.g. AWDL between iPhone and Mac).
    public func requestEngineList(timeout: TimeInterval = 5) async throws -> [RuntimeRemoteEngineDescriptor] {
        // Bypasses the standard `dispatch` because the client arm needs a
        // configurable per-call timeout, and the local arm always returns an
        // empty list (no engine-list provider runs on a non-server engine).
        guard let remoteRole = source.remoteRole, remoteRole.isClient else { return [] }
        guard let connection else { throw RequestError.senderConnectionIsLose }
        return try await connection.sendMessage(name: .engineList, timeout: timeout)
    }

    public func pushEngineListChanged(_ descriptors: [RuntimeRemoteEngineDescriptor]) async throws {
        let hasConnection = connection != nil
        let isServer = source.remoteRole?.isServer == true
        guard let connection, isServer else {
            #log(.debug, category: .engineMirroring, "pushEngineListChanged skipped: connection=\(hasConnection, privacy: .public), isServer=\(isServer, privacy: .public)")
            return
        }
        #log(.debug, category: .engineMirroring, "pushEngineListChanged sending \(descriptors.count, privacy: .public) descriptors")
        try await connection.sendMessage(name: .engineListChanged, request: descriptors)
        #log(.debug, category: .engineMirroring, "pushEngineListChanged sent successfully")
    }
}

// MARK: - Log Categories

// `#log(category:)` logs to the category and names it in front of each message: `[EngineMirroring] …`.
private extension LogCategory {
    static let engineMirroring = LogCategory("EngineMirroring", prefixesMessages: true)
}
