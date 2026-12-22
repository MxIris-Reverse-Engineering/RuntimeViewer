import Combine
import Foundation
import FoundationToolbox
import OrderedCollections
import Dependencies
import DependenciesMacros
import RuntimeViewerCore
import RuntimeViewerCommunication
import RuntimeViewerInjection

/// Discovers, connects, groups and shares runtime engines for one process.
///
/// Links no UI framework on purpose: icons, Rx bridging and user notifications
/// are layered on by `RuntimeViewerApplication`, so a headless process can own
/// an instance of this type alone. Which responsibilities an instance takes on
/// is fixed by its ``RuntimeEngineManagerConfiguration``; the Mac app uses
/// `.application`, a windowless host `.headlessHost`, the iOS, iPadOS and
/// visionOS app `.deviceApplication`.
///
/// Builds on every platform. What only the Mac has — the embedded XPC
/// services, the privileged helper daemon, Mac Catalyst — is reached through
/// seams whose live values are in `RuntimeEngineManager+PlatformServices.swift`.
@Loggable
@MainActor
public final class RuntimeEngineManager {
    #if os(macOS)
    fileprivate static let shared = RuntimeEngineManager(configuration: .application)
    #else
    fileprivate static let shared = RuntimeEngineManager(configuration: .deviceApplication)
    #endif

    /// What this instance was told to bring up. Fixed at construction.
    public let configuration: RuntimeEngineManagerConfiguration

    // MARK: - Published State

    @Published
    public private(set) var systemRuntimeEngines: [RuntimeEngine] = []

    @Published
    public internal(set) var attachedRuntimeEngines: [RuntimeEngine] = []

    @Published
    public private(set) var bonjourRuntimeEngines: [RuntimeEngine] = []

    @Published
    public private(set) var mirroredEngines: OrderedDictionary<String, RuntimeEngine> = [:]

    /// Engines reading a file from disk, listed under ``RuntimeHostInfo/files``.
    /// A suspended one stays listed; see *Files* below.
    @Published
    public private(set) var fileRuntimeEngines: [RuntimeEngine] = []

    /// Engines of Load Frameworks' instances, one per instance, listed under
    /// ``RuntimeHostInfo/frameworkInstances``; see *Framework instances* below.
    @Published
    public private(set) var frameworkInstanceEngines: [RuntimeEngine] = []

    @Published
    public private(set) var runtimeEngineSections: [RuntimeEngineSection] = []

    /// Whether engines borrow the shared cache images My Mac and My Mac (Mac
    /// Catalyst) keep, instead of each indexing them in its own process. On by
    /// default; the app turns it off from Settings › Developer, to compare
    /// with every engine keeping its own. Turning it off or on hands every
    /// engine its owners anew.
    public var sharesSharedCacheImages = true {
        didSet {
            guard oldValue != sharesSharedCacheImages else { return }
            updateSharedCacheOwners()
        }
    }

    // MARK: - Private State

    /// The shared cache this process maps, partitioned between its two
    /// owners; `nil` where no engine can share it — off Apple Silicon, or
    /// running under Rosetta. Read once: the cache does not change while a
    /// process runs.
    private let sharedCachePartition: RuntimeSharedCachePartition?

    /// Which attached processes map this process's shared cache, and whether
    /// this process can share its own at all. Test seam.
    var sharedCacheEligibility: RuntimeSharedCacheEligibility

    /// The update of every engine's owners under way; see
    /// `updateSharedCacheOwners()`.
    private var sharedCacheOwnersUpdate: Task<Void, Never>?

    /// The file each file engine reads, by engine identifier.
    private var filesByEngineID: [String: RuntimeFile] = [:]

    /// The file engines whose process was let go: stopped, still listed.
    private var suspendedFileEngineIDs: Set<String> = []

    /// The latest read of each file engine's file, by engine identifier:
    /// under way while its process reads the file, then finished — or failed,
    /// with why. ``waitUntilFileIsRead(by:)`` waits on it.
    private var fileReadsByEngineID: [String: Task<Void, any Error>] = [:]

    /// The last read or stop started on each file engine, by engine
    /// identifier. Each waits for the one before it, so a stop never cuts
    /// into a read and two reads never race for the engine's connection.
    private var lastFileEngineOperationsByEngineID: [String: Task<Void, Never>] = [:]

    /// Monotonic token per file-backed engine whose file-service read task is
    /// currently queued or in flight. Inserted synchronously in
    /// `startReadingFile` and cleared only when that exact generation finishes,
    /// so concurrent wakeups share the same read instead of spawning a second
    /// file service instance while `engine.state` is still `.disconnected`.
    private var inFlightFileReadGenerationsByEngineID: [String: UInt64] = [:]

    private var nextFileReadGeneration: UInt64 = 0

    /// Where file engines read their files: in an instance of the app's file
    /// service on the Mac, in this process everywhere else. Tests replace it
    /// to serve the file from an anonymous listener, or to read it here.
    var fileReading = FileReading.live

    /// Whether files are read in this process (iOS, visionOS) rather than in
    /// instances of a file service (macOS). An engine that read its file in
    /// this process cannot be suspended, only taken off the list
    /// (``terminateRuntimeEngine(for:because:)``).
    public var readsFilesInThisProcess: Bool {
        if case .inThisProcess = fileReading { return true }
        return false
    }

    /// Where framework instances run: in instances of the app's framework
    /// service on the Mac, nowhere elsewhere. Tests replace it to serve an
    /// instance from an anonymous listener.
    var frameworkInstanceLaunching = FrameworkInstanceLaunching.live

    /// Each framework instance's first connection, by engine identifier.
    private var frameworkInstanceConnectionsByEngineID: [String: Task<Void, any Error>] = [:]

    /// The reads in this process under way, by the source of the file being
    /// read: a second request for the file waits for the first instead of
    /// reading it again. Only for ``FileReading/inThisProcess``.
    private var inProcessFileReadsBySource: [RuntimeSource: Task<RuntimeEngine, any Error>] = [:]

    /// The built-in on-demand system cache engines (`.driverKitCache`,
    /// `.kernelCache`, and `.exclaveKitCache`) registered in
    /// `systemRuntimeEngines`. Each starts suspended with no process running
    /// and is woken on demand when a window switches to it or the CLI requests it.
    private var onDemandSystemCacheEnginesBySource: [RuntimeSource: RuntimeEngine] = [:]

    /// How the built-in DriverKit cache is located and served. Test seam.
    var driverKitCacheLaunching: DriverKitCacheLaunching

    /// How the built-in Kernel cache is located and served. Test seam.
    var kernelCacheLaunching: KernelCacheLaunching

    /// How the built-in ExclaveKit shared cache is located and served. Test seam.
    var exclaveKitCacheLaunching: ExclaveKitCacheLaunching

    /// Serializes on-demand in-process loading of each built-in system cache
    /// engine in a standalone CLI host that embeds no file service.
    private var inProcessOnDemandCacheReadTasksBySource: [RuntimeSource: Task<RuntimeEngine, any Error>] = [:]

    /// Lifecycle events of an on-demand consumer (such as a CLI command)
    /// holding a built-in on-demand system cache engine without a document
    /// window.
    public enum OnDemandSystemCacheDemandActivity: Sendable {
        /// A demand consumer started using the engine; cancel any pending idle
        /// suspension while it is active.
        case began(RuntimeEngine)
        /// The last active demand consumer finished using the engine; idle
        /// suspension may begin if no document occupies it.
        case ended(RuntimeEngine)
    }

    public typealias DriverKitCacheDemandActivity = OnDemandSystemCacheDemandActivity

    /// Number of in-flight on-demand consumers (such as CLI commands) currently
    /// using each built-in on-demand system cache engine.
    private var activeOnDemandCacheDemandCountBySource: [RuntimeSource: Int] = [:]

    /// Whether any on-demand consumer (such as an in-flight CLI command) is
    /// currently holding `engine`.
    public func hasActiveOnDemandCacheDemand(for engine: RuntimeEngine) -> Bool {
        guard onDemandSystemCacheEnginesBySource[engine.source] === engine else { return false }
        return (activeOnDemandCacheDemandCountBySource[engine.source] ?? 0) > 0
    }

    /// Whether any on-demand consumer (such as an in-flight CLI command) is
    /// currently holding the built-in DriverKit cache engine.
    public var hasActiveDriverKitCacheDemand: Bool {
        (activeOnDemandCacheDemandCountBySource[.driverKitCache] ?? 0) > 0
    }

    /// Whether any on-demand consumer (such as an in-flight CLI command) is
    /// currently holding the built-in Kernel cache engine.
    public var hasActiveKernelCacheDemand: Bool {
        (activeOnDemandCacheDemandCountBySource[.kernelCache] ?? 0) > 0
    }

    /// Whether any on-demand consumer (such as an in-flight CLI command) is
    /// currently holding the built-in ExclaveKit cache engine.
    public var hasActiveExclaveKitCacheDemand: Bool {
        (activeOnDemandCacheDemandCountBySource[.exclaveKitCache] ?? 0) > 0
    }

    private let onDemandSystemCacheDemandActivitySubject = PassthroughSubject<OnDemandSystemCacheDemandActivity, Never>()

    /// Fires when on-demand CLI usage of a built-in system cache engine
    /// (DriverKit, Kernel, or ExclaveKit) begins or finishes, so
    /// `RuntimeFileEngineParking` never suspends an in-flight command and
    /// starts the grace period only after the last command ends.
    public var onDemandSystemCacheDemandActivity: AnyPublisher<OnDemandSystemCacheDemandActivity, Never> {
        onDemandSystemCacheDemandActivitySubject.eraseToAnyPublisher()
    }

    /// DriverKit-only view of ``onDemandSystemCacheDemandActivity``.
    public var driverKitCacheDemandActivity: AnyPublisher<DriverKitCacheDemandActivity, Never> {
        onDemandSystemCacheDemandActivitySubject
            .filter { activity in
                switch activity {
                case .began(let engine), .ended(let engine):
                    return engine.source == .driverKitCache
                }
            }
            .eraseToAnyPublisher()
    }

    private let browser = RuntimeNetworkBrowser()

    /// Endpoints already connected, keyed by ``RuntimeNetworkEndpoint/uniqueKey``.
    ///
    /// Deliberately *not* keyed by service name. An iOS peer advertises one
    /// name per device, so keying by name means the second payload-carrying
    /// process on one device (several injected processes inside one simulator,
    /// say) is written off as a duplicate of the first and never connects.
    private var knownBonjourEndpointKeys: Set<String> = []

    /// Endpoints that were rediscovered while a stale engine with the same key
    /// was still being torn down. After `terminateRuntimeEngine` clears the key,
    /// we re-issue `connectToBonjourEndpoint` for any pending entry so the user
    /// gets auto-reconnected (e.g. when the iOS server resumes from background
    /// suspension and re-advertises Bonjour before the old NWConnection has
    /// timed out on this side).
    private var pendingReconnectEndpoints: [String: RuntimeNetworkEndpoint] = [:]

    private static let maxRetryAttempts = 3

    private static let retryBaseDelay: UInt64 = 2_000_000_000 // 2 seconds in nanoseconds

    private var bonjourServerEngine: RuntimeEngine?

    /// The Mac Catalyst client engine whose peer — the embedded service or the
    /// helper application — has answered, tracked by identity so a relaunch
    /// replaces exactly this one. `nil` while none is up, including for the
    /// whole of a launch attempt.
    private var macCatalystRuntimeEngine: RuntimeEngine?

    /// The launch or relaunch of the Mac Catalyst engine in flight, if any.
    /// ``relaunchMacCatalystRuntimeEngine()`` cancels and awaits it before
    /// starting over, so two attempts never race for the helper.
    private var macCatalystLaunchTask: Task<Void, Never>?

    /// How the Mac Catalyst engine is brought up, on the embedded service or
    /// with the helper application; `nil` where there is no Mac Catalyst —
    /// every platform but the Mac. The test seam.
    private let macCatalystLaunching: MacCatalystLaunching?

    /// Subscription to the helper daemon's availability; see
    /// ``MacCatalystLaunching/HelperApplication/daemonBecameAvailable``.
    private var daemonAvailabilitySubscription: AnyCancellable?

    private var proxyServers: [String: RuntimeEngineProxyServer] = [:]

    /// Identifiers of engines that currently own a proxy server. Test seam.
    var proxyServerIdentifiers: Set<String> { Set(proxyServers.keys) }

    /// Icon bytes each mirrored engine's descriptor carried, keyed by engine ID.
    /// Kept as data: decoding an image is the app layer's job, reached through
    /// ``remoteIconData(for:)``.
    private var remoteIconDataByEngineID: [String: Data] = [:]

    /// Connection-level events for whoever sits above the manager; see
    /// ``eventPublisher``. Not replayed: a subscriber only hears what happens
    /// after it subscribes.
    private let eventSubject = PassthroughSubject<RuntimeEngineManagerEvent, Never>()

    /// Subscriptions that live as long as the manager (engine sharing).
    private var cancellables: Set<AnyCancellable> = []

    /// Bonjour client engines whose remotes don't support engine sharing
    /// (returned 0 descriptors). These are shown directly in the Toolbar
    /// instead of being hidden as management-only connections.
    private(set) var directBonjourEngines: Set<ObjectIdentifier> = []

    /// Per-engine liveness ping. AWDL-routed peers (iOS / visionOS / Apple TV)
    /// can leave a TCP connection in `.ready` long after the remote process has
    /// died — TCP keepalive probes get answered by the host kernel even when
    /// the app is gone, so NWConnection never fires `.disconnected`. The
    /// heartbeat re-sends `engineList` on a fixed cadence and `stop()`s the
    /// engine after `bonjourHeartbeatMaxConsecutiveFailures` consecutive
    /// timeouts, letting the existing disconnect path drop the stale entry.
    private(set) var bonjourHeartbeatTasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    /// Per-engine state-observation tokens, keyed by engine identity.
    ///
    /// Stored per engine (mirroring `bonjourHeartbeatTasks`) so
    /// `terminateRuntimeEngine` can cancel an engine's observation *before*
    /// calling `stop()` on it. Without that ordering, `stop()`'s `.disconnected`
    /// emission would re-enter `terminateRuntimeEngine` and double-fire the
    /// disconnect notification. It also stops the observations from leaking —
    /// previously one subscription per engine accumulated in a shared
    /// bag and was never released.
    private var stateObservationTokens: [ObjectIdentifier: AnyCancellable] = [:]

    private static let bonjourHeartbeatInterval: UInt64 = 30_000_000_000 // 30 seconds
    /// 15 s tolerates AWDL congestion: when a remote peer (especially a
    /// simulator routed through a VM) finishes connecting, it pushes a
    /// multi-MB `imageList` blob before it can answer our small `engineList`
    /// request. Observed round-trips of 11 s on a healthy Vision Pro
    /// simulator make a 5 s deadline too aggressive — the request would time
    /// out even though the response was already in flight.
    private static let bonjourHeartbeatTimeout: TimeInterval = 15
    private static let bonjourHeartbeatMaxConsecutiveFailures = 2

    /// Initial-handshake retry. AWDL channel slots can miss a single
    /// `engineList` request even on a healthy peer, then succeed on the next
    /// attempt. One retry absorbs that without prematurely demoting the engine
    /// to direct.
    private static let initialEngineListMaxAttempts = 2
    private static let initialEngineListRetryDelay: UInt64 = 1_000_000_000 // 1 second
    /// Wait briefly after the connection becomes ready before issuing the
    /// first `engineList` request. The remote peer typically pushes its
    /// initial `imageList` (often >1 MB) immediately on connect; sending the
    /// request right away forces the small RPC to queue behind that bulk
    /// transfer on AWDL, which can blow the timeout. A 2 s grace gives the
    /// initial push time to drain.
    private static let initialEngineListPreflightDelay: UInt64 = 2_000_000_000 // 2 seconds

    // MARK: - Socket Injection Persistence

    private struct InjectedSocketEndpointRecord: Codable {
        let pid: pid_t
        let appName: String
    }

    /// The directory under Application Support the app keeps its files in:
    /// `RuntimeViewer-Debug` for a Debug build, as `Settings.applicationDirectoryName`
    /// says — a module this one cannot import. A Debug app and the released one
    /// must not share the records below: each listens again for the processes
    /// in them at launch and drops the ones it cannot reconnect, so a shared
    /// file let each take over or forget the other's injected processes
    /// (CA.16 of the 2026-11-16 codebase audit).
    #if DEBUG
    static let applicationDirectoryName = "RuntimeViewer-Debug"
    #else
    static let applicationDirectoryName = "RuntimeViewer"
    #endif

    static var injectedSocketEndpointsFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: applicationDirectoryName, directoryHint: .isDirectory)
            .appending(path: "injected-socket-endpoints.json", directoryHint: .notDirectory)
    }

    private func loadInjectedSocketEndpointRecords() -> [InjectedSocketEndpointRecord] {
        let fileURL = Self.injectedSocketEndpointsFileURL
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([InjectedSocketEndpointRecord].self, from: data)) ?? []
    }

    private func saveInjectedSocketEndpointRecords(_ records: [InjectedSocketEndpointRecord]) {
        let fileURL = Self.injectedSocketEndpointsFileURL
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic])
    }

    private func addInjectedSocketEndpointRecord(pid: pid_t, appName: String) {
        var records = loadInjectedSocketEndpointRecords()
        records.removeAll { $0.pid == pid }
        records.append(InjectedSocketEndpointRecord(pid: pid, appName: appName))
        saveInjectedSocketEndpointRecords(records)
    }

    private func removeInjectedSocketEndpointRecord(pid: pid_t) {
        var records = loadInjectedSocketEndpointRecords()
        records.removeAll { $0.pid == pid }
        saveInjectedSocketEndpointRecords(records)
    }

    // MARK: - Initialization

    public convenience init(configuration: RuntimeEngineManagerConfiguration) {
        self.init(configuration: configuration, startupHandler: nil)
    }

    /// The pieces of the Mac Catalyst launch that reach outside this process:
    /// the XPC client engine and, when its peer is the helper application,
    /// that application and how long it gets to answer. Tests replace them to
    /// drive both paths without a daemon or a Catalyst process.
    struct MacCatalystLaunching {
        /// The helper application a client engine waits for: opened through
        /// the daemon, connecting back through it.
        struct HelperApplication {
            /// Opens a fresh helper instance through the daemon.
            var launch: @MainActor () async throws -> Void

            /// Ends the running helper, if any, once its engine is torn down.
            var terminate: @MainActor () async -> Void

            /// How long the helper gets to connect back. It is a cold Catalyst
            /// app launch plus two XPC round-trips through the daemon, seconds
            /// rather than milliseconds on a busy machine.
            var handshakeTimeout: TimeInterval

            /// Fires when the helper daemon is installed again or becomes
            /// enabled, which is when a helper launched against the old daemon
            /// has to go.
            var daemonBecameAvailable: @MainActor () -> AnyPublisher<Void, Never> = { Empty().eraseToAnyPublisher() }
        }

        /// Creates the client engine and connects it. On the embedded service
        /// that is the whole launch: the connection's `hello` is what starts
        /// the service, and it fails here when the service cannot run.
        var makeConnectedEngine: @MainActor () async throws -> RuntimeEngine

        /// The helper application to open and wait for, or `nil` when the
        /// engine's peer is the app's embedded Mac Catalyst service.
        var helperApplication: HelperApplication?

        // `live` is in RuntimeEngineManager+PlatformServices.swift.
    }

    /// Why the Mac Catalyst engine was not brought up, beyond the transport
    /// errors the engine and the helper client throw themselves.
    public enum MacCatalystHelperError: LocalizedError {
        /// The helper was launched but never connected back within the
        /// handshake timeout. The helper reached a daemon that did not hold
        /// this process's endpoint (a different variant's daemon, or one
        /// reinstalled after the endpoint was registered), or it never got
        /// as far as asking.
        case handshakeTimedOut(TimeInterval)

        public var errorDescription: String? {
            switch self {
            case .handshakeTimedOut(let timeout):
                return "The Mac Catalyst helper did not connect back within \(Int(timeout)) seconds. It may have reached a different helper daemon than this app; reinstalling the helper service from Settings restarts the connection."
            }
        }
    }

    /// `startupHandler` is the test seam. When set, every step the
    /// configuration selects is handed to it and nothing is performed, so a
    /// test can assert which steps a configuration maps to without starting
    /// Bonjour or talking to the helper daemon. The other two stand in for
    /// what this platform has: the Mac Catalyst launch, and whether processes
    /// can be probed for the shared cache they map.
    init(
        configuration: RuntimeEngineManagerConfiguration,
        startupHandler: ((RuntimeEngineManagerConfiguration.StartupStep) -> Void)?,
        macCatalystLaunching: MacCatalystLaunching? = .live,
        driverKitCacheLaunching: DriverKitCacheLaunching = .live,
        kernelCacheLaunching: KernelCacheLaunching = .live,
        exclaveKitCacheLaunching: ExclaveKitCacheLaunching = .live,
        sharedCacheEligibility: RuntimeSharedCacheEligibility = .live
    ) {
        self.configuration = configuration
        self.macCatalystLaunching = macCatalystLaunching
        self.driverKitCacheLaunching = driverKitCacheLaunching
        self.kernelCacheLaunching = kernelCacheLaunching
        self.exclaveKitCacheLaunching = exclaveKitCacheLaunching
        self.sharedCacheEligibility = sharedCacheEligibility
        self.sharedCachePartition = sharedCacheEligibility.sharesThisProcessSharedCache() ? RuntimeSharedCachePartition.current() : nil
        #log(.info,"RuntimeEngineManager initializing, local instance ID: \(RuntimeNetworkBonjour.localInstanceID, privacy: .public), configuration: \(String(describing: configuration), privacy: .public)")

        let startupSteps = configuration.startupSteps
        if let startupHandler {
            startupSteps.forEach(startupHandler)
            return
        }

        // Start Bonjour server BEFORE browser so the local service's TXT record
        // (containing localInstanceID) is registered with the Bonjour daemon
        // by the time the browser discovers it.
        if startupSteps.contains(.bonjourServer) {
            startBonjourServer()
        }

        if startupSteps.contains(.bonjourBrowser) {
            startBonjourBrowser()
        }

        Task { @MainActor in
            if startupSteps.contains(.systemEngines) {
                #log(.info,"Launching system runtime engines...")
                await self.launchSystemRuntimeEngines()
                #log(.info,"System runtime engines launched")
            }
            if startupSteps.contains(.injectedEngineReconnection) {
                await self.reconnectInjectedEngines()
            }
        }

        if startupSteps.contains(.engineSharing) {
            startSharingEngines()
        }

        if startupSteps.contains(.systemEngines), let helperApplication = macCatalystLaunching?.helperApplication {
            observeDaemonAvailability(of: helperApplication)
        }
    }

    /// Relaunches the Mac Catalyst engine whenever the helper daemon is
    /// (re)installed or becomes enabled. Two situations need it: the daemon
    /// was missing at launch, so the engine was never created and nothing
    /// else would create it until the next launch; and the daemon was
    /// reinstalled while this process ran, which empties the registry the
    /// helper looks this process's endpoint up in, so a helper launched
    /// against the old daemon is waiting on a registration that no longer
    /// exists.
    ///
    /// Only the helper application path goes through the daemon; an engine
    /// on the embedded service never notices it, so nothing subscribes then.
    private func observeDaemonAvailability(of helperApplication: MacCatalystLaunching.HelperApplication) {
        daemonAvailabilitySubscription = helperApplication.daemonBecameAvailable()
            .sink { [weak self] in
                guard let self else { return }
                #log(.info, "Helper daemon became available; relaunching the Mac Catalyst runtime engine")
                self.relaunchMacCatalystRuntimeEngine()
            }
    }

    private func startBonjourBrowser() {
        browser.start(
            onAdded: { [weak self] endpoint in
                guard let self else { return }
                if endpoint.instanceID == RuntimeNetworkBonjour.localInstanceID {
                    #log(.info,"Skipping self Bonjour endpoint: \(endpoint.name, privacy: .public), instanceID: \(endpoint.instanceID ?? "nil", privacy: .public)")
                    return
                }
                if Self.isAnotherApplicationOnThisMac(deviceID: endpoint.deviceID, deviceMetadata: endpoint.deviceMetadata) {
                    #log(.info, "Skipping Bonjour endpoint \(endpoint.name, privacy: .public), another RuntimeViewer on this Mac (instanceID: \(endpoint.instanceID ?? "nil", privacy: .public))")
                    return
                }
                #log(.info,"Bonjour endpoint discovered: \(endpoint.name, privacy: .public), instanceID: \(endpoint.instanceID ?? "nil", privacy: .public), attempting connection...")
                Task { @MainActor in
                    await self.connectToBonjourEndpoint(endpoint)
                }
            },
            onRemoved: { [weak self] endpoint in
                guard let self else { return }
                #log(.info,"Bonjour endpoint removed: \(endpoint.name, privacy: .public)")
                // Do NOT clear knownBonjourEndpointKeys here. The Bonjour service
                // is de-registered whenever the NWListener is cancelled (e.g., after
                // accepting a connection), causing the endpoint to flap. Clearing
                // the key here would allow a duplicate connection when the endpoint
                // reappears. Instead, rely on terminateRuntimeEngine (called on
                // actual disconnect) to clear the key and allow reconnection.
                _ = self
            }
        )
    }

    /// Whether a Bonjour peer is another RuntimeViewer for Mac on this Mac —
    /// a release build and a debug build side by side, or a second copy. The
    /// browser leaves such a peer alone.
    ///
    /// Its own-identity check cannot: `localInstanceID` lives in each build's
    /// own preferences, so two builds are strangers to each other. Yet such a
    /// peer reaches this Mac's very runtime, so mirroring it only lists this
    /// Mac a second time, under the same name — and it takes the peer's one
    /// Bonjour connection, which another Mac's RuntimeViewer then cannot have.
    ///
    /// Only a native macOS process is skipped: an iOS app running on this Mac
    /// publishes the same device ID but serves a runtime of its own, and a
    /// simulator publishes its own UDID. A peer missing either key predates
    /// them and is connected to as before.
    nonisolated static func isAnotherApplicationOnThisMac(
        deviceID: String?,
        deviceMetadata: RuntimeDeviceMetadata?,
        localDeviceID: String = RuntimeNetworkBonjour.localDeviceID
    ) -> Bool {
        guard let deviceID, let deviceMetadata else { return false }
        return deviceID == localDeviceID && deviceMetadata.isMacOS
    }

    private func startBonjourServer() {
        // The readable, launch-stable service name every peer now advertises.
        // Process-level identity travels in the TXT record instead; see
        // `RuntimeNetworkBonjour.localServiceName` for why the name itself must
        // not carry it.
        #if os(macOS)
        // Synchronous on the Mac: `startSharingEngines()` reads the server
        // engine right after this returns. The two names are the same on macOS.
        startBonjourServer(named: RuntimeNetworkBonjour.localServiceName)
        #else
        // A device advertises the name its user gave it, which only resolves
        // asynchronously; the synchronous one falls back to the model name. An
        // older Mac that reads no TXT record titles its window and keys the
        // device's sidebar state by this name. Nothing reads the server engine
        // right away here: a device shares no engines.
        Task { @MainActor in
            self.startBonjourServer(named: await RuntimeNetworkBonjour.resolvedServiceName())
        }
        #endif
    }

    /// The engine the Bonjour server runs on, not yet connected: it serves
    /// the engine list, and this process's own runtime when the configuration
    /// says so. Test seam — connecting it would advertise on the network.
    static func makeBonjourServerEngine(named name: String, configuration: RuntimeEngineManagerConfiguration) -> RuntimeEngine {
        let source = RuntimeSource.bonjour(name: name, identifier: .init(rawValue: name), role: .server)
        return RuntimeEngine(source: source, pushesRuntimeData: configuration.bonjourServerPushesRuntimeData)
    }

    private func startBonjourServer(named name: String) {
        let engine = Self.makeBonjourServerEngine(named: name, configuration: configuration)
        bonjourServerEngine = engine

        #log(.info,"Starting Bonjour server with name: \(name, privacy: .public), pushing runtime data: \(engine.pushesRuntimeData, privacy: .public)")

        Task { @MainActor in
            do {
                try await engine.connect()
                #log(.info,"Bonjour server connected with name: \(name, privacy: .public)")
            } catch {
                #log(.error,"Failed to start Bonjour server: \(error, privacy: .public)")
            }
        }
    }

    // MARK: - Bonjour Connection

    private func connectToBonjourEndpoint(_ endpoint: RuntimeNetworkEndpoint, attempt: Int = 0) async {
        let endpointKey = endpoint.uniqueKey
        guard !knownBonjourEndpointKeys.contains(endpointKey) else {
            // The endpoint was rediscovered before the previous engine for this
            // key finished tearing down. Stash it so `terminateRuntimeEngine`
            // can pick it up and reconnect once the old engine is fully gone.
            #log(.info,"Skipping duplicate Bonjour endpoint: \(endpoint.name, privacy: .public), key: \(endpointKey, privacy: .public), queueing for reconnect after current engine terminates")
            pendingReconnectEndpoints[endpointKey] = endpoint
            return
        }
        // A fresh connection attempt for this key supersedes any pending one.
        pendingReconnectEndpoints.removeValue(forKey: endpointKey)
        knownBonjourEndpointKeys.insert(endpointKey)

        do {
            // Device-level `hostID` groups every engine on one device into a
            // single section; the entry inside it is titled with the peer's
            // process name. That is the shape local Mac injection already
            // produces, and it is what a simulator carrying several injected
            // payloads has to produce too. Peers that publish neither key fall
            // back to what they have always sent.
            let remoteHostInfo = RuntimeHostInfo(
                hostID: endpoint.deviceID ?? endpoint.instanceID ?? endpoint.name,
                hostName: endpoint.hostName ?? endpoint.name,
                metadata: endpoint.deviceMetadata ?? .current
            )
            // One string, used twice on purpose. The engine's display name and
            // the process half of its bookmark scope must be the same value,
            // because the migration that reads old bookmarks off disk can only
            // recover the process name from the stored display name. Let the
            // two drift and a migrated bookmark lands under a key this engine
            // never asks for.
            let engineName = endpoint.processName ?? endpoint.name
            if endpoint.deviceID == nil {
                #log(.info, "Bonjour endpoint \(endpoint.name, privacy: .public) publishes no device ID; its bookmarks and sidebar state fall back to legacy keys")
            }
            let runtimeEngine = RuntimeEngine(
                source: .bonjour(name: engineName, identifier: .init(rawValue: endpointKey), role: .client),
                hostInfo: remoteHostInfo,
                // Cycle detection stays on `instanceID`: it identifies the
                // advertising *installation*, which is the thing a mirrored
                // engine can loop back through.
                originChain: [endpoint.instanceID ?? endpoint.name],
                bookmarkScope: .bonjour(deviceID: endpoint.deviceID, processName: engineName, role: .client)
            )
            try await runtimeEngine.connect(credential: .bonjour(endpoint))
            appendBonjourRuntimeEngine(runtimeEngine)
            #log(.info,"Successfully connected to Bonjour endpoint: \(endpoint.name, privacy: .public)")

            // Request the remote peer's engine list for mirroring
            Task { @MainActor in
                await self.discoverEngineList(of: runtimeEngine, endpointName: endpoint.name)
            }
        } catch {
            #log(.error,"Failed to connect to Bonjour endpoint: \(endpoint.name, privacy: .public) (attempt \(attempt + 1, privacy: .public)): \(error, privacy: .public)")

            if attempt < Self.maxRetryAttempts {
                let delay = Self.retryBaseDelay * UInt64(1 << attempt) // 2s, 4s, 8s
                #log(.info,"Retrying Bonjour connection to \(endpoint.name, privacy: .public) in \(delay / 1_000_000_000, privacy: .public)s...")
                try? await Task.sleep(nanoseconds: delay)
                knownBonjourEndpointKeys.remove(endpointKey)
                await connectToBonjourEndpoint(endpoint, attempt: attempt + 1)
            } else {
                knownBonjourEndpointKeys.remove(endpointKey)
                #log(.error,"Exhausted retry attempts for Bonjour endpoint: \(endpoint.name, privacy: .public)")
            }
        }
    }

    /// Asks a Bonjour peer that has just connected for the engines it shares,
    /// a moment after it connected, and either mirrors them or marks the peer
    /// as a direct engine; then starts its heartbeat.
    ///
    /// The peer can disconnect — and be terminated — during the seconds this
    /// waits and asks. Nothing is done for a peer no longer among the Bonjour
    /// engines: its cleanup has already run, so a mirror, a direct-engine mark
    /// or a heartbeat started for it now would stay behind (KnownIssues UR.5).
    func discoverEngineList(of runtimeEngine: RuntimeEngine, endpointName: String) async {
        // Let the remote's initial imageList push drain before
        // competing for the AWDL channel with our small RPC.
        try? await Task.sleep(nanoseconds: Self.initialEngineListPreflightDelay)
        #log(.debug, category: .engineMirroring, "requesting engine list from \(endpointName, privacy: .public)...")
        // Deadline per attempt: peers without engine sharing (iOS, visionOS) or
        // whose bonjour transport is silently dead (e.g. flaky AWDL) would otherwise
        // hang this Task forever. One retry absorbs an AWDL slot miss before the
        // catch block marks the engine as a direct bonjour entry.
        var lastError: Error?
        for attempt in 1...Self.initialEngineListMaxAttempts {
            do {
                let descriptors = try await runtimeEngine.requestEngineList(timeout: Self.bonjourHeartbeatTimeout)
                #log(.debug, category: .engineMirroring, "received \(descriptors.count, privacy: .public) descriptors from \(endpointName, privacy: .public)")
                guard isListedBonjourEngine(runtimeEngine) else { return }
                if descriptors.isEmpty {
                    #log(.debug, category: .engineMirroring, "remote \(endpointName, privacy: .public) returned 0 descriptors, marking as direct engine")
                    self.directBonjourEngines.insert(ObjectIdentifier(runtimeEngine))
                    self.rebuildSections()
                } else {
                    self.handleEngineListChanged(descriptors, from: runtimeEngine)
                }
                self.startBonjourHeartbeat(for: runtimeEngine)
                return
            } catch {
                lastError = error
                #log(.error, category: .engineMirroring, "requestEngineList attempt \(attempt, privacy: .public)/\(Self.initialEngineListMaxAttempts, privacy: .public) failed for \(endpointName, privacy: .public): \(error, privacy: .public)")
                if attempt < Self.initialEngineListMaxAttempts {
                    try? await Task.sleep(nanoseconds: Self.initialEngineListRetryDelay)
                }
            }
        }
        guard isListedBonjourEngine(runtimeEngine) else { return }
        #log(.error, category: .engineMirroring, "giving up on engine list for \(endpointName, privacy: .public), marking as direct: \(String(describing: lastError), privacy: .public)")
        self.directBonjourEngines.insert(ObjectIdentifier(runtimeEngine))
        self.rebuildSections()
        self.startBonjourHeartbeat(for: runtimeEngine)
    }

    private func isListedBonjourEngine(_ runtimeEngine: RuntimeEngine) -> Bool {
        bonjourRuntimeEngines.contains { $0 === runtimeEngine }
    }

    private func appendBonjourRuntimeEngine(_ bonjourRuntimeEngine: RuntimeEngine) {
        bonjourRuntimeEngines.append(bonjourRuntimeEngine)
        observeRuntimeEngineState(bonjourRuntimeEngine)
        rebuildSections()
    }

    // MARK: - Events

    /// Connection-level events, delivered on the main actor. The app turns them
    /// into user notifications; a headless host may log or ignore them.
    ///
    /// Nothing is replayed, so subscribe before the first engine can connect.
    /// The app does this in `applicationDidFinishLaunching`, which runs before
    /// the run loop gets to any of the connection tasks `init` scheduled.
    public var eventPublisher: AnyPublisher<RuntimeEngineManagerEvent, Never> {
        eventSubject.eraseToAnyPublisher()
    }

    // MARK: - Engine Lifecycle

    public var runtimeEngines: [RuntimeEngine] {
        systemRuntimeEngines + attachedRuntimeEngines + bonjourRuntimeEngines + mirroredEngines.values.elements + fileRuntimeEngines
            + frameworkInstanceEngines
    }

    /// `.local` cannot fail; the Mac Catalyst engine is best effort.
    ///
    /// The two used to share one `throws` path, so a Catalyst helper that would
    /// not launch also skipped the reconnection of injected processes that ran
    /// after it. Now the failure is logged, reported as
    /// ``RuntimeEngineManagerEvent/catalystHelperUnavailable(_:)``, and nothing
    /// else is held up by it.
    /// Internal, not private: a test brings the system engines up through it
    /// with the Mac Catalyst launch stood in for, to see them borrow from each
    /// other.
    func launchSystemRuntimeEngines() async {
        #log(.info,"Appending local runtime engine")
        systemRuntimeEngines.append(.local)
        if let driverKitCacheFile = driverKitCacheLaunching.locateCache() {
            registerOnDemandSystemCacheEngine(source: .driverKitCache, file: driverKitCacheFile)
        }
        if let kernelCacheFile = kernelCacheLaunching.locateCache() {
            registerOnDemandSystemCacheEngine(source: .kernelCache, file: kernelCacheFile)
        }
        if let exclaveKitCacheFile = exclaveKitCacheLaunching.locateCache() {
            registerOnDemandSystemCacheEngine(source: .exclaveKitCache, file: exclaveKitCacheFile)
        }
        rebuildSections()
        guard macCatalystLaunching != nil else { return }
        // Not awaited: the handshake wait can run to its timeout when the
        // helper is broken, and injected-process reconnection should not sit
        // behind it. A relaunch finds the task here and supersedes it.
        macCatalystLaunchTask = Task { @MainActor in
            await self.launchMacCatalystRuntimeEngineReportingFailure()
        }
    }

    private func registerOnDemandSystemCacheEngine(source: RuntimeSource, file: RuntimeFile) {
        let engine = RuntimeEngine(source: source)
        onDemandSystemCacheEnginesBySource[source] = engine
        filesByEngineID[engine.engineID] = file
        suspendedFileEngineIDs.insert(engine.engineID)
        systemRuntimeEngines.append(engine)
        #log(.info, "Registered on-demand \(source.description, privacy: .public) runtime engine for \(file.url.path, privacy: .public)")
    }

    private func isOnDemandSystemCacheEngine(_ engine: RuntimeEngine) -> Bool {
        onDemandSystemCacheEnginesBySource[engine.source] === engine
    }

    private func onDemandCacheCredential(for source: RuntimeSource, file: RuntimeFile) throws -> RuntimeConnectionCredential? {
        switch source {
        case .driverKitCache:
            return try driverKitCacheLaunching.credential(file)
        case .kernelCache:
            return try kernelCacheLaunching.credential(file)
        case .exclaveKitCache:
            return try exclaveKitCacheLaunching.credential(file)
        default:
            return nil
        }
    }

    /// The built-in DriverKit cache engine currently registered, if any. Test seam.
    var currentDriverKitCacheRuntimeEngine: RuntimeEngine? {
        onDemandSystemCacheEnginesBySource[.driverKitCache]
    }

    /// The built-in Kernel cache engine currently registered, if any. Test seam.
    var currentKernelCacheRuntimeEngine: RuntimeEngine? {
        onDemandSystemCacheEnginesBySource[.kernelCache]
    }

    /// The built-in ExclaveKit cache engine currently registered, if any. Test seam.
    var currentExclaveKitCacheRuntimeEngine: RuntimeEngine? {
        onDemandSystemCacheEnginesBySource[.exclaveKitCache]
    }

    /// Tears the Mac Catalyst engine down, if one is up, and brings it up
    /// again — with a fresh helper on the helper application path. Safe to
    /// call while a launch is in flight: that launch is cancelled and awaited
    /// first.
    ///
    /// Does nothing for a configuration that does not launch system engines,
    /// nor where there is no Mac Catalyst.
    public func relaunchMacCatalystRuntimeEngine() {
        guard configuration.launchesSystemEngines, let macCatalystLaunching else { return }
        let previousLaunchTask = macCatalystLaunchTask
        previousLaunchTask?.cancel()
        macCatalystLaunchTask = Task { @MainActor in
            await previousLaunchTask?.value
            self.terminateMacCatalystRuntimeEngine()
            await macCatalystLaunching.helperApplication?.terminate()
            await self.launchMacCatalystRuntimeEngineReportingFailure()
        }
    }

    /// Waits for the launch or relaunch in flight, if any. Test seam: the
    /// tasks are private so nothing outside can leave the manager half-way
    /// through a launch.
    func waitForMacCatalystLaunch() async {
        await macCatalystLaunchTask?.value
    }

    /// The Mac Catalyst engine currently up, if any. Test seam.
    var currentMacCatalystRuntimeEngine: RuntimeEngine? {
        macCatalystRuntimeEngine
    }

    private func terminateMacCatalystRuntimeEngine() {
        guard let runtimeEngine = macCatalystRuntimeEngine else { return }
        #log(.info, "Tearing down the Mac Catalyst runtime engine before relaunching it")
        terminateRuntimeEngine(for: runtimeEngine.source)
        macCatalystRuntimeEngine = nil
    }

    private func launchMacCatalystRuntimeEngineReportingFailure() async {
        do {
            try await launchMacCatalystRuntimeEngine()
        } catch is CancellationError {
            #log(.info, "Mac Catalyst runtime engine launch superseded by a relaunch")
        } catch {
            #log(.error,"Failed to launch the Mac Catalyst runtime engine: \(error, privacy: .public)")
            eventSubject.send(.catalystHelperUnavailable(error))
        }
    }

    /// Brings the Mac Catalyst engine up and only then makes it visible.
    ///
    /// On the embedded service, connecting is the proof: the connection's
    /// `hello` is a round trip to the service it just started, so an engine
    /// that connected has a live peer.
    ///
    /// On the helper application path it is not. `RuntimeEngine.connect()`
    /// on a client source reports `.connected` as soon as its own listener is
    /// registered with the daemon; it does not wait for the helper. The
    /// helper connects back through the daemon it resolves on *its* side, and
    /// when that is not the daemon this process registered with — the helper
    /// belongs to another build variant, or the daemon was replaced in
    /// between — it fails quietly and the engine would sit in the menu with
    /// nothing behind it, loading forever. So the engine is probed until the
    /// helper answers, bounded by ``MacCatalystLaunching/HelperApplication/handshakeTimeout``,
    /// and appended only after that. The attach flow does the same for
    /// injected processes with
    /// ``confirmAttachedRuntimeEngineConnected(name:identifier:isSandbox:timeout:)``.
    private func launchMacCatalystRuntimeEngine() async throws {
        guard let macCatalystLaunching else { return }
        #log(.info,"Creating Mac Catalyst client runtime engine...")
        let macCatalystClientEngine = try await macCatalystLaunching.makeConnectedEngine()
        let helperApplication = macCatalystLaunching.helperApplication
        do {
            try Task.checkCancellation()
            if let helperApplication {
                try await waitForHelperApplication(helperApplication, toAnswer: macCatalystClientEngine)
            }
        } catch {
            await macCatalystClientEngine.stop()
            throw error
        }
        macCatalystRuntimeEngine = macCatalystClientEngine
        // Keep the local Mac section order stable: My Mac, My Mac (Mac Catalyst),
        // My Mac (DriverKit), My Mac (Kernel), then My Mac (ExclaveKit), even
        // though Catalyst connects asynchronously.
        if let firstOnDemandCacheIndex = systemRuntimeEngines.firstIndex(where: { isOnDemandSystemCacheEngine($0) }) {
            systemRuntimeEngines.insert(macCatalystClientEngine, at: firstOnDemandCacheIndex)
        } else {
            systemRuntimeEngines.append(macCatalystClientEngine)
        }
        if helperApplication != nil {
            observeRuntimeEngineState(macCatalystClientEngine)
        } else {
            // Not observed, the same as `.local`: when the service exits, its
            // connection reattaches to the relaunched one by itself, the engine
            // only goes `.disconnected` and back, and documents walk back to the
            // image list. Observing would remove the engine on that first
            // `.disconnected`. The one event observing would have produced is
            // the connection the engine has just made.
            #log(.info,"Mac Catalyst runtime engine connected to the embedded service")
            eventSubject.send(.engineConnected(macCatalystClientEngine))
        }
        rebuildSections()
    }

    /// Opens the helper application and waits for it to connect back; see
    /// ``launchMacCatalystRuntimeEngine()`` for why connecting is not enough.
    private func waitForHelperApplication(
        _ helperApplication: MacCatalystLaunching.HelperApplication,
        toAnswer macCatalystClientEngine: RuntimeEngine
    ) async throws {
        #log(.info,"Mac Catalyst client engine connected, launching helper...")
        try await helperApplication.launch()
        let timeout = helperApplication.handshakeTimeout
        #log(.info,"Mac Catalyst helper launched, waiting up to \(timeout, privacy: .public)s for it to connect back")
        guard await Self.pollUntilPeerAnswers(engine: macCatalystClientEngine, timeout: timeout) else {
            try Task.checkCancellation()
            throw MacCatalystHelperError.handshakeTimedOut(timeout)
        }
        try Task.checkCancellation()
        #log(.info,"Mac Catalyst helper connected back")
    }

    private func reconnectInjectedEngines() async {
        #if os(macOS)
        await InjectedXPCEngineReconnection.reconnect(in: self)
        #endif
        await reconnectInjectedSocketEngines()
    }

    /// Brings up the local half of the transport an injected Mac process will
    /// connect back to, and returns the engine so the caller can confirm the
    /// handshake with ``confirmAttachedRuntimeEngineConnected(name:identifier:isSandbox:timeout:)``.
    @discardableResult
    public func launchAttachedRuntimeEngine(name: String, identifier: String, isSandbox: Bool) async throws -> RuntimeEngine {
        let runtimeSource = if isSandbox {
            RuntimeSource.localSocket(name: name, identifier: .init(rawValue: identifier), role: .client)
        } else {
            RuntimeSource.remote(name: name, identifier: .init(rawValue: identifier), role: .client)
        }

        #log(.info,"Launching attached runtime engine: \(name, privacy: .public) (identifier: \(identifier, privacy: .public), sandbox: \(isSandbox, privacy: .public))")
        let runtimeEngine = RuntimeEngine(source: runtimeSource)
        try await runtimeEngine.connect()
        #log(.info,"Attached runtime engine connected: \(name, privacy: .public)")
        attachedRuntimeEngines.append(runtimeEngine)
        observeRuntimeEngineState(runtimeEngine)

        if isSandbox, let pid = Int32(identifier) {
            addInjectedSocketEndpointRecord(pid: pid, appName: name)
        }
        rebuildSections()
        // Before a document can be put on it: one whose background work
        // started first would index the target's shared cache images in the
        // target, before the engine knew they are borrowed.
        await waitForSharedCacheOwnersUpdate()
        return runtimeEngine
    }

    /// Why an engine is being torn down.
    ///
    /// Carried because one teardown is not like another for an injected device
    /// engine: the device has been holding its target awake since the
    /// injection, and whether that hold is given back depends entirely on
    /// which of these it is. Everything else here treats them alike.
    public enum TerminationReason: Sendable, Equatable {
        /// The user detached, or an attach failed and is rolling back.
        case requested

        /// The connection to it went away, carrying whatever the transport
        /// said about how.
        case connectionLost(RuntimeConnectionError?)

        /// Its payload advertised itself over Bonjour instead of dialling the
        /// rendezvous, so the listener that nobody dialled is being dropped
        /// while the advertised engine takes over.
        case supersededByAdvertisement
    }

    /// Whether a teardown should tell the device it may suspend the target
    /// again.
    ///
    /// Only two of the three give the hold back. A dropped link does not,
    /// because the target is still being inspected and the payload is dialling
    /// back in; and an advertisement superseding the listener does not, because
    /// the engine that won the race is inspecting the very process whose hold
    /// this is — the record moves to it rather than being released.
    static func releasesKeepAwakeHold(onTerminationBecause reason: TerminationReason) -> Bool {
        switch reason {
        case .requested:
            return true
        case .connectionLost(let error):
            return injectedDeviceEngineIsFinished(afterDisconnectWith: error)
        case .supersededByAdvertisement:
            return false
        }
    }

    /// Whether a `.disconnected` is the end of an injected device engine, or
    /// only its payload having to dial back in.
    ///
    /// **The payload dials one address and port and can never be told
    /// another.** They come from the rendezvous staged beside it, and
    /// re-injecting the same path returns the already-loaded image without
    /// running its constructor, so a listener closed here is closed for the
    /// life of the target: every later attach reports injection success and
    /// then times out. Keeping it open costs a row in the list that a detach
    /// clears.
    ///
    /// The transport already draws the line this needs. A socket error is the
    /// *link* — the 25-second keepalive budget expiring over a device's Wi-Fi,
    /// or a reset — and the payload survives it. A peer close is the
    /// *process*, and a killed process closes its sockets through the kernel,
    /// so `kill -9` lands here too; no timer is needed to notice a target that
    /// really died. No error at all is this side's own `stop()`.
    ///
    /// This policy came from loopback, where every disconnect did mean the
    /// target was gone, which is why it was safe to tear down on all of them.
    static func injectedDeviceEngineIsFinished(afterDisconnectWith error: RuntimeConnectionError?) -> Bool {
        guard let error else { return true }
        switch error {
        case .peerClosed:
            return true
        case .socketError, .networkError, .xpcError, .timeout, .listenerWaiting, .notConnected, .unknown:
            return false
        }
    }

    public func terminateRuntimeEngine(for source: RuntimeSource, because reason: TerminationReason = .requested) {
        #log(
            .info,
            "Terminating runtime engine: \(source.description, privacy: .public) because \(String(describing: reason), privacy: .public)"
        )
        var pendingBonjourReconnect: RuntimeNetworkEndpoint?
        if case .bonjour(_, let identifier, let role) = source, role.isClient {
            // The identifier, not the name — the name is the peer's process
            // display name and no longer identifies the endpoint on its own.
            let endpointKey = identifier.rawValue
            knownBonjourEndpointKeys.remove(endpointKey)
            // If the same endpoint was rediscovered while we were still tearing
            // down this engine (typical when the iOS server resumes from
            // background suspension), reconnect to it now.
            pendingBonjourReconnect = pendingReconnectEndpoints.removeValue(forKey: endpointKey)
        }
        if case .localSocket(_, let socketIdentifier, .client) = source, let pid = Int32(socketIdentifier.rawValue) {
            removeInjectedSocketEndpointRecord(pid: pid)
        }
        // The device has been holding the target awake since the injection.
        // Whether that is given back now depends on *why* this teardown is
        // happening: a detach or the target exiting, yes; a dropped link or an
        // advertisement superseding the listener, no — the target is still
        // being inspected in both of those.
        //
        // Not restricted to `.injectedTCP`: a payload that advertised itself
        // has its hold filed under the `.bonjour` source that won the race, so
        // that is the source whose teardown has to give it back. The dictionary
        // lookup is the real guard — a source that holds nothing is a no-op.
        if awakeTargetsByInjectedSource[source] != nil {
            if Self.releasesKeepAwakeHold(onTerminationBecause: reason) {
                stopKeepingDeviceTargetAwake(forInjectedSource: source)
            } else {
                #log(
                    .info,
                    "Keeping \(source.description, privacy: .public)'s target awake across this teardown: \(String(describing: reason), privacy: .public)"
                )
            }
        }
        let removedEngines = runtimeEngines.filter { $0.source == source }
        if let macCatalystRuntimeEngine, removedEngines.contains(where: { $0 === macCatalystRuntimeEngine }) {
            self.macCatalystRuntimeEngine = nil
        }
        if let onDemandEngine = onDemandSystemCacheEnginesBySource[source], removedEngines.contains(where: { $0 === onDemandEngine }) {
            onDemandSystemCacheEnginesBySource.removeValue(forKey: source)
            activeOnDemandCacheDemandCountBySource.removeValue(forKey: source)
            inProcessOnDemandCacheReadTasksBySource.removeValue(forKey: source)?.cancel()
            filesByEngineID.removeValue(forKey: onDemandEngine.engineID)
            suspendedFileEngineIDs.remove(onDemandEngine.engineID)
            fileReadsByEngineID.removeValue(forKey: onDemandEngine.engineID)
            lastFileEngineOperationsByEngineID.removeValue(forKey: onDemandEngine.engineID)
            inFlightFileReadGenerationsByEngineID.removeValue(forKey: onDemandEngine.engineID)
        }
        for engine in removedEngines {
            remoteIconDataByEngineID.removeValue(forKey: engine.engineID)
            stopBonjourHeartbeat(for: engine)
            // Cancel the engine's state observation before `stop()` runs below,
            // so the `.disconnected` it emits can't re-enter this method or
            // double-fire a disconnect notification.
            stateObservationTokens.removeValue(forKey: ObjectIdentifier(engine))?.cancel()
        }
        systemRuntimeEngines.removeAll { $0.source == source }
        attachedRuntimeEngines.removeAll { $0.source == source }
        for engine in bonjourRuntimeEngines where engine.source == source {
            directBonjourEngines.remove(ObjectIdentifier(engine))
        }
        bonjourRuntimeEngines.removeAll { $0.source == source }
        for engine in fileRuntimeEngines where engine.source == source {
            filesByEngineID.removeValue(forKey: engine.engineID)
            suspendedFileEngineIDs.remove(engine.engineID)
            fileReadsByEngineID.removeValue(forKey: engine.engineID)
            lastFileEngineOperationsByEngineID.removeValue(forKey: engine.engineID)
            inFlightFileReadGenerationsByEngineID.removeValue(forKey: engine.engineID)
        }
        fileRuntimeEngines.removeAll { $0.source == source }
        for engine in frameworkInstanceEngines where engine.source == source {
            frameworkInstanceConnectionsByEngineID.removeValue(forKey: engine.engineID)?.cancel()
        }
        frameworkInstanceEngines.removeAll { $0.source == source }
        rebuildSections()

        // Release each removed engine's underlying connection now, deterministically,
        // instead of waiting for ARC to deallocate the engine. The socket-server
        // transport (`RuntimeLocalSocketServerConnection`) otherwise leaks its
        // listening socket: its accept loop stays parked in `accept()`, pinning the
        // connection so `deinit` never runs. Because the listen port is derived
        // deterministically from the target's identifier, the leaked bind would make
        // a re-injection of the same target fail with EADDRINUSE.
        for engine in removedEngines {
            Task { await engine.stop() }
        }

        if let pendingBonjourReconnect {
            #log(.info,"Reconnecting to pending Bonjour endpoint after termination: \(pendingBonjourReconnect.name, privacy: .public)")
            Task { @MainActor in
                await self.connectToBonjourEndpoint(pendingBonjourReconnect)
            }
        }
    }

    public func terminateAttachedRuntimeEngine(name: String, identifier: String, isSandbox: Bool) {
        if isSandbox {
            terminateRuntimeEngine(for: .localSocket(name: name, identifier: .init(rawValue: identifier), role: .client))
        } else {
            terminateRuntimeEngine(for: .remote(name: name, identifier: .init(rawValue: identifier), role: .client))
        }
    }

    // MARK: - Injected Device Engines

    /// This end of the channel a payload on a device dials.
    ///
    /// Business client, socket server: the payload runs inside a process whose
    /// sandbox denies `network-bind`, so this side is the one that listens. See
    /// `RuntimeSource.injectedTCP`.
    static func injectedDeviceSource(name: String, rendezvous: RuntimePayloadRendezvous) -> RuntimeSource {
        .injectedTCP(
            name: name,
            host: rendezvous.hostAddress,
            port: rendezvous.hostPort,
            identifier: .init(rawValue: rendezvous.claimToken),
            role: .client,
        )
    }

    /// Starts listening for a payload that has not been injected yet.
    ///
    /// Before, not after: the payload is handed the address and port in its
    /// rendezvous, and it dials them as it starts up. A listener brought up
    /// afterwards would race the payload's first attempt — survivably, since it
    /// retries, but every retry is half a second of a user watching nothing
    /// happen.
    ///
    /// - Parameters:
    ///   - deviceHostInfo: The identity of the device being injected, taken from
    ///     the engine the injection was requested through. Passed in rather than
    ///     defaulted, because the default is *this machine's* identity and the
    ///     engine list is grouped by it — an injected device process would
    ///     otherwise be listed under the Mac, beside its own local processes.
    ///   - deviceIdentifier: That device's identifier, for the bookmark scope.
    ///     Gives a process the same stable identity whichever way its payload
    ///     reported in, so bookmarks survive a re-injection.
    @discardableResult
    public func launchInjectedDeviceEngine(
        name: String,
        rendezvous: RuntimePayloadRendezvous,
        deviceHostInfo: RuntimeHostInfo,
        deviceIdentifier: String,
        deviceEngine: RuntimeEngine,
        processIdentifier: pid_t,
    ) async throws -> RuntimeEngine {
        let runtimeSource = Self.injectedDeviceSource(name: name, rendezvous: rendezvous)
        #log(
            .info,
            "Listening for an injected device payload for \(name, privacy: .public) on \(rendezvous.hostAddress, privacy: .public):\(rendezvous.hostPort, privacy: .public)"
        )
        let runtimeEngine = Self.makeInjectedDeviceEngine(
            name: name,
            rendezvous: rendezvous,
            deviceHostInfo: deviceHostInfo,
            deviceIdentifier: deviceIdentifier,
        )
        try await runtimeEngine.connect()
        // Recorded here rather than before `connect()`: the release is hung off
        // `terminateRuntimeEngine(for:because:)`, and the caller only reaches
        // the path that calls it once this function has returned — so a
        // `connect()` that throws (a port taken from under the advisory check,
        // an address that stopped being local) would leave a record nothing
        // ever reclaims. Still before the injection, which is what the hold is
        // taken for, so nothing is missed by waiting this long.
        awakeTargetsByInjectedSource[runtimeSource] = AwakeDeviceTarget(
            deviceHostID: deviceEngine.hostInfo.hostID,
            processIdentifier: processIdentifier,
        )
        attachedRuntimeEngines.append(runtimeEngine)
        observeRuntimeEngineState(runtimeEngine)
        rebuildSections()
        return runtimeEngine
    }

    /// The engine ``launchInjectedDeviceEngine(name:rendezvous:deviceHostInfo:deviceIdentifier:)``
    /// brings up, built but not connected.
    ///
    /// Separate so what it is built *with* can be held still by a test: both of
    /// the identities below were wrong at first in ways nothing would have
    /// caught — the engine list groups by host, and bookmarks are filed by scope,
    /// and neither is visible until a device is attached.
    static func makeInjectedDeviceEngine(
        name: String,
        rendezvous: RuntimePayloadRendezvous,
        deviceHostInfo: RuntimeHostInfo,
        deviceIdentifier: String,
    ) -> RuntimeEngine {
        RuntimeEngine(
            source: injectedDeviceSource(name: name, rendezvous: rendezvous),
            hostInfo: deviceHostInfo,
            // Deliberately the same shape a payload that advertised itself gets:
            // this *is* that process on that device, and which transport carried
            // it back is not part of its identity. The claim token is not part of
            // it either, for the opposite reason — it describes one injection
            // rather than the process, so filing bookmarks under it would lose
            // them on every re-injection.
            bookmarkScope: .bonjour(deviceID: deviceIdentifier, processName: name, role: .client)
        )
    }

    public func terminateInjectedDeviceEngine(name: String, rendezvous: RuntimePayloadRendezvous) {
        terminateRuntimeEngine(for: Self.injectedDeviceSource(name: name, rendezvous: rendezvous))
    }

    /// Which device process each injected engine corresponds to, and through
    /// which engine to reach that device.
    ///
    /// Exists only so a teardown can give back what the injection had to take:
    /// the device holds a RunningBoard assertion on the target for the whole
    /// life of the engine, and `.injectedTCP` carries the rendezvous rather
    /// than the pid, so the pairing has to be remembered here.
    private struct AwakeDeviceTarget {
        /// The device's identity, **not a reference to the engine serving it**.
        ///
        /// A Bonjour link that drops and is rediscovered is a *new*
        /// `RuntimeEngine` object: the old one is torn down and released. A
        /// reference held here — even a weak one — is therefore nil by the time
        /// most releases happen, and the device is never told it may suspend the
        /// target, which keeps an app running in the background until the
        /// jailbroken variant itself exits. Resolving the current engine at
        /// release time is what survives a reconnect.
        let deviceHostID: String
        let processIdentifier: pid_t
    }

    private var awakeTargetsByInjectedSource: [RuntimeSource: AwakeDeviceTarget] = [:]

    /// Tells the device it can let an injected target be suspended again.
    ///
    /// A device with no engine left is not a failure: the user can detach the
    /// jailbroken variant while an injected engine is still up, and then there
    /// is nobody to tell — the hold dies with the variant that took it.
    private func stopKeepingDeviceTargetAwake(forInjectedSource source: RuntimeSource) {
        guard let target = awakeTargetsByInjectedSource.removeValue(forKey: source) else { return }
        guard let deviceEngine = bonjourRuntimeEngines.first(where: { $0.hostInfo.hostID == target.deviceHostID })
        else {
            #log(
                .info,
                "No engine left for device \(target.deviceHostID, privacy: .public); its hold on pid \(target.processIdentifier, privacy: .public) ends with it"
            )
            return
        }
        let processIdentifier = target.processIdentifier
        Task {
            await deviceEngine.stopKeepingProcessAwake(withIdentifier: processIdentifier)
        }
    }

    /// Moves a hold from the listener that was dropped to the engine that
    /// actually attached.
    ///
    /// The advertised engine is inspecting the very process the hold was taken
    /// for, so the hold has to outlive the listener and be released when *that*
    /// engine goes. Without this the record stays filed under a source nothing
    /// will ever tear down again, and the target is never let go.
    private func transferKeepAwakeHold(fromInjectedSource source: RuntimeSource, toEngineWith advertisedSource: RuntimeSource) {
        guard let target = awakeTargetsByInjectedSource.removeValue(forKey: source) else { return }
        awakeTargetsByInjectedSource[advertisedSource] = target
        #log(
            .info,
            "Moved the hold on pid \(target.processIdentifier, privacy: .public) from \(source.description, privacy: .public) to \(advertisedSource.description, privacy: .public)"
        )
    }

    /// Waits for a just-injected device payload to report in — **whichever way
    /// it does**.
    ///
    /// Two ways, raced rather than chosen, because which one a payload takes is
    /// decided inside the payload at compile time and the host cannot read it
    /// off anything:
    ///
    /// - it dials the rendezvous, which is what a current device payload does;
    /// - it advertises itself over Bonjour, which is what a simulator payload
    ///   does and what a device app built before the rendezvous existed does.
    ///
    /// Racing is also the whole mixed-version story. The host always sends a
    /// rendezvous and always listens, so a peer that ignores it is not a failure
    /// case needing its own branch — it simply wins the other half of the race.
    /// Trying to tell a simulator from a device here instead would mean deciding
    /// it from the advertised model identifier, which is a guess.
    ///
    /// The losing half is torn down, including the listener nobody dialled.
    @discardableResult
    public func awaitInjectedDeviceEngine(
        name: String,
        rendezvous: RuntimePayloadRendezvous,
        deviceID: String,
        processIdentifier: pid_t,
        timeout: TimeInterval = 30,
    ) async throws -> RuntimeEngine {
        let listeningSource = Self.injectedDeviceSource(name: name, rendezvous: rendezvous)
        guard let listeningEngine = attachedRuntimeEngines.first(where: { $0.source == listeningSource }) else {
            throw AttachedEngineHandshakeError.engineNotFound(name: name)
        }

        #log(
            .info,
            "Waiting for \(name, privacy: .public) (pid \(processIdentifier, privacy: .public)) to report in, by rendezvous or by advertisement (timeout: \(timeout, privacy: .public)s)"
        )

        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let advertisedEngine = injectedBonjourEngine(deviceID: deviceID, processIdentifier: processIdentifier) {
                #log(.info, "\(name, privacy: .public) advertised itself instead of dialling; dropping the listener")
                // The hold belongs to the process that just attached, not to
                // the listener being dropped. Moved first, so the teardown has
                // nothing left to release under the listening source.
                transferKeepAwakeHold(fromInjectedSource: listeningSource, toEngineWith: advertisedEngine.source)
                terminateRuntimeEngine(for: listeningSource, because: .supersededByAdvertisement)
                return advertisedEngine
            }
            // The probe is the authority, not the engine's state: `connect()`
            // brought up only the listener and already reported `.connected`,
            // which says nothing about whether anyone dialled it. The socket
            // transport throws immediately while no peer has been accepted, so
            // this costs nothing per round until one has.
            if (try? await listeningEngine.requestEngineList(timeout: 2)) != nil {
                #log(.info, "\(name, privacy: .public) dialled in and answered")
                return listeningEngine
            }
            // `try`, not `try?`: swallowing cancellation would turn this into a
            // main-actor spin for the rest of the timeout.
            try await Task.sleep(nanoseconds: Self.injectedBonjourEnginePollInterval)
        } while Date() < deadline

        // One last look at both, for the same reason the Bonjour wait takes one:
        // an arrival during the final sleep must not be reported as a timeout.
        if let advertisedEngine = injectedBonjourEngine(deviceID: deviceID, processIdentifier: processIdentifier) {
            transferKeepAwakeHold(fromInjectedSource: listeningSource, toEngineWith: advertisedEngine.source)
            terminateRuntimeEngine(for: listeningSource, because: .supersededByAdvertisement)
            return advertisedEngine
        }
        if (try? await listeningEngine.requestEngineList(timeout: 2)) != nil {
            return listeningEngine
        }

        #log(.error, "\(name, privacy: .public) never reported in within \(timeout, privacy: .public)s")
        throw AttachedEngineHandshakeError.injectedDeviceEngineNeverReportedIn(
            name: name,
            processIdentifier: processIdentifier
        )
    }

    // MARK: - Attached Engine Handshake Confirmation

    public enum AttachedEngineHandshakeError: LocalizedError {
        case engineNotFound(name: String)
        case handshakeTimedOut(name: String)
        case bonjourEngineNeverAdvertised(name: String, processIdentifier: pid_t)
        case injectedDeviceEngineNeverReportedIn(name: String, processIdentifier: pid_t)
        case simulatorDeviceUnidentifiable(name: String, processIdentifier: pid_t)

        public var errorDescription: String? {
            switch self {
            case .engineNotFound(let name):
                return "Could not find the runtime engine for \(name) to confirm its connection."
            case .bonjourEngineNeverAdvertised(let name, let processIdentifier):
                return """
                    Timed out waiting for \(name) (pid \(processIdentifier)) to appear on the network after injection.

                    A simulator payload does not connect back the way a Mac one does — it advertises itself over Bonjour and this app's browser picks it up. The injection RPC returned successfully, so either the payload never finished starting up, or its advertisement never reached this machine.

                    Check the simulator's own log for the payload's startup lines; `xcrun simctl spawn <udid> log show` shows them, the host's `log show` does not.
                    """
            case .injectedDeviceEngineNeverReportedIn(let name, let processIdentifier):
                // Deliberately not the simulator message above. That one sends
                // the reader to `simctl`, which does not exist for a device,
                // and blames an advertisement the device payload does not make.
                return """
                    Timed out waiting for \(name) (pid \(processIdentifier)) to report back after injection.

                    The injection itself succeeded, so the payload was loaded into the process. It should then have connected out to this Mac on the address and port it was handed, and it never did.

                    Two causes account for most of these. The target may have been suspended — an iOS app in the background is not scheduled, so the payload inside it never gets to run. Or this Mac may not be reachable from the device: check that the device is on the same network, that macOS's firewall is not blocking incoming connections, and — if the device is a virtual machine — that its network mode allows inbound connections rather than being outbound-only.

                    The device's own log has the payload's startup lines, including the address it tried.
                    """
            case .simulatorDeviceUnidentifiable(let name, let processIdentifier):
                return """
                    Could not tell which simulator \(name) (pid \(processIdentifier)) belongs to.

                    A simulator process is an ordinary host process, so its pid alone cannot identify the payload's advertisement — pids are per device, and another peer on this network may be using the same one. CoreSimulator records the answer in the target's SIMULATOR_UDID environment variable, and reading it failed.
                    """
            case .handshakeTimedOut(let name):
                return """
                    Timed out waiting for \(name) to connect back after injection.

                    The injection RPC returned successfully, but the injected server never opened its channel back. This almost always means the target process's sandbox refused to load the injected dylib — the remote dlopen() failed silently and the server never ran.

                    Common cause: strict seatbelt daemons (e.g. sharingd, rapportd, and similar system services) enforce a sandbox profile that denies file-map-executable for third-party paths and does not honour any sandbox extension for it. These processes cannot be inspected via code injection regardless of code signature, injection technique, or extension class.

                    For non-system apps, verify the target has `com.apple.security.get-task-allow` and that the RuntimeViewerServer framework at its install path is readable to the target's sandbox.
                    """
            }
        }
    }

    /// Confirms the just-injected peer actually connected back, throwing if it never does.
    ///
    /// `RuntimeEngine.connect()` only brings up the local half of the transport (the
    /// socket server's listener, or the XPC client's broker connection) and then
    /// optimistically reports `.connected`; it does not wait for the injected server to
    /// connect back. When the peer never does — e.g. its sandbox denies the channel — no
    /// `.disconnected` event is ever produced, so the engine would otherwise linger in
    /// `attachedRuntimeEngines` forever with no error surfaced. This probes the peer with a
    /// lightweight round-trip, retrying to absorb the post-injection connect delay, bounded
    /// by `timeout`. On failure the caller is expected to tear the engine down (the attach
    /// flow's error path calls `terminateAttachedRuntimeEngine`).
    public func confirmAttachedRuntimeEngineConnected(name: String, identifier: String, isSandbox: Bool, timeout: TimeInterval = 10) async throws {
        let source: RuntimeSource = isSandbox
            ? .localSocket(name: name, identifier: .init(rawValue: identifier), role: .client)
            : .remote(name: name, identifier: .init(rawValue: identifier), role: .client)

        guard let runtimeEngine = attachedRuntimeEngines.first(where: { $0.source == source }) else {
            throw AttachedEngineHandshakeError.engineNotFound(name: name)
        }

        #log(.info, "Confirming injected peer for \(name, privacy: .public) connected back (timeout: \(timeout, privacy: .public)s)")
        guard await Self.pollUntilPeerAnswers(engine: runtimeEngine, timeout: timeout) else {
            #log(.error, "Injected peer for \(name, privacy: .public) never connected back within \(timeout, privacy: .public)s")
            throw AttachedEngineHandshakeError.handshakeTimedOut(name: name)
        }
        #log(.info, "Injected peer for \(name, privacy: .public) confirmed connected")
    }

    /// How often ``awaitInjectedBonjourEngine(name:deviceID:processIdentifier:timeout:)`` re-checks for
    /// the advertised engine. Bonjour discovery plus the engine handshake take
    /// seconds, not milliseconds, so a tight poll would only burn main-actor
    /// hops.
    private static let injectedBonjourEnginePollInterval: UInt64 = 500_000_000 // 0.5 seconds

    /// Waits for a just-injected simulator process to show up as a Bonjour engine.
    ///
    /// The Mac injection path launches a client engine *before* injecting and
    /// then confirms the payload connected back to it. A simulator payload does
    /// neither: its transport is chosen at compile time and is always Bonjour
    /// (see `RuntimeViewerServer.main()`), so it advertises itself and the
    /// browser already running in this process connects to it — no engine to
    /// launch here, only one to wait for.
    ///
    /// Matching is on device *and* pid. A simulator process is a real host
    /// process, so the pid the payload publishes in its TXT record is the one
    /// that was injected — but a pid namespace is per device, so the pid alone
    /// does not identify the advertisement. The endpoint key is
    /// `{deviceID}-{pid}` and both halves are required.
    ///
    /// Returns the engine once it has connected.
    @discardableResult
    public func awaitInjectedBonjourEngine(
        name: String,
        deviceID: String,
        processIdentifier: pid_t,
        timeout: TimeInterval = 30
    ) async throws -> RuntimeEngine {
        #log(.info, "Waiting for injected Bonjour engine: \(name, privacy: .public) (pid: \(processIdentifier, privacy: .public), timeout: \(timeout, privacy: .public)s)")

        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let runtimeEngine = injectedBonjourEngine(deviceID: deviceID, processIdentifier: processIdentifier) {
                #log(.info, "Injected Bonjour engine appeared for \(name, privacy: .public)")
                return runtimeEngine
            }
            // `try`, not `try?`. Swallowing the cancellation error would turn
            // this into a main-actor spin: `Task.sleep` throws immediately once
            // cancelled, so the loop would re-run with no delay until the
            // deadline. Nothing cancels this today — the only caller drops the
            // task handle on the floor — but the function is public, and the
            // first caller that does cancel would freeze the UI for 30s.
            try await Task.sleep(nanoseconds: Self.injectedBonjourEnginePollInterval)
        } while Date() < deadline

        // One last look: the engine may have arrived while the final sleep was
        // in flight, and reporting a timeout for a connection that exists would
        // tear down a perfectly good engine.
        if let runtimeEngine = injectedBonjourEngine(deviceID: deviceID, processIdentifier: processIdentifier) {
            #log(.info, "Injected Bonjour engine appeared for \(name, privacy: .public) on the final check")
            return runtimeEngine
        }

        #log(.error, "Injected Bonjour engine never advertised for \(name, privacy: .public) within \(timeout, privacy: .public)s")
        throw AttachedEngineHandshakeError.bonjourEngineNeverAdvertised(name: name, processIdentifier: processIdentifier)
    }

    /// The Bonjour engine belonging to `processIdentifier` on `deviceID`, if it
    /// has connected.
    func injectedBonjourEngine(deviceID: String, processIdentifier: pid_t) -> RuntimeEngine? {
        let clientIdentifiers = bonjourRuntimeEngines.compactMap { runtimeEngine -> (identifier: String, engine: RuntimeEngine)? in
            guard case .bonjour(_, let identifier, let role) = runtimeEngine.source, role.isClient else {
                return nil
            }
            return (identifier.rawValue, runtimeEngine)
        }
        guard let matched = Self.injectedBonjourEngineIdentifier(
            among: clientIdentifiers.map(\.identifier),
            deviceID: deviceID,
            processIdentifier: processIdentifier
        ) else { return nil }
        return clientIdentifiers.first { $0.identifier == matched }?.engine
    }

    /// Picks the endpoint key belonging to the payload injected into
    /// `processIdentifier` on the simulator `deviceID`.
    ///
    /// Whole-key equality, never "ends with the pid". A pid namespace is per
    /// device: an iPhone on this network, or a simulator on somebody else's
    /// Mac, can be advertising a process whose pid equals the one just injected
    /// here. Matching on the trailing component alone reports a successful
    /// attach for a payload that never started — the wait returns on its first
    /// poll and the sheet closes, while the target never advertised at all.
    static func injectedBonjourEngineIdentifier(
        among identifiers: some Sequence<String>,
        deviceID: String,
        processIdentifier: pid_t
    ) -> String? {
        let expected = "\(deviceID)-\(processIdentifier)"
        return identifiers.first { $0 == expected }
    }

    /// Polls the engine with a lightweight `engineList` round-trip until the peer answers,
    /// returning `true` on success or `false` once `timeout` elapses.
    ///
    /// The probe and the deadline race through an `AsyncStream`; the first to yield wins. A
    /// deadline that resolves independently is deliberate: the XPC transport ignores
    /// per-request timeouts (`RuntimeConnection`'s default `sendMessage(name:timeout:)`), so a
    /// single probe can block indefinitely — taking the first yielded value lets this return
    /// on the deadline even then, abandoning (not awaiting) the stuck probe. The socket
    /// transport instead throws `notConnected` immediately while no peer has accepted, which
    /// the retry loop absorbs until the injected client connects.
    private static func pollUntilPeerAnswers(engine: RuntimeEngine, timeout: TimeInterval) async -> Bool {
        let (stream, continuation) = AsyncStream<Bool>.makeStream()

        // `engine` is captured weakly on purpose. As the comment above says, a
        // stuck probe is abandoned rather than awaited, and `probeTask.cancel()`
        // below cannot interrupt an XPC send that ignores cancellation — so this
        // task can outlive the poll indefinitely. Holding the engine strongly
        // there would pin it (and everything it indexed) for the rest of the
        // process; weakly, the abandoned probe simply exits once the manager
        // releases the engine. The engine stays alive for the duration of a
        // normal poll because the caller is awaiting this function.
        let probeTask = Task { [weak engine] in
            while !Task.isCancelled {
                guard let engine else { return }
                if (try? await engine.requestEngineList(timeout: 3)) != nil {
                    continuation.yield(true)
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }

        let deadlineTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            continuation.yield(false)
        }

        // Cancellation of the calling task ends the poll at once with a
        // negative answer, so a relaunch does not wait out the deadline.
        var didConnect = false
        await withTaskCancellationHandler {
            for await value in stream {
                didConnect = value
                break
            }
        } onCancel: {
            continuation.yield(false)
        }
        probeTask.cancel()
        deadlineTask.cancel()
        return didConnect
    }

    // MARK: - Injected Endpoint Reconnection

    // Reconnecting to injected apps over XPC, through the helper daemon's
    // registry, is in RuntimeEngineManager+PlatformServices.swift.

    /// Reconnects to already-injected sandboxed apps by reading persisted
    /// socket endpoint records and recreating socket servers.
    private func reconnectInjectedSocketEngines() async {
        let records = loadInjectedSocketEndpointRecords()
        guard !records.isEmpty else {
            Self.logger.info("No injected socket endpoints to reconnect")
            return
        }
        Self.logger.info("Found \(records.count) injected socket endpoint(s) to reconnect")

        var aliveRecords: [InjectedSocketEndpointRecord] = []

        for record in records {
            // Check if the process is still alive
            guard kill(record.pid, 0) == 0 || errno == EPERM else {
                Self.logger.info("Injected socket endpoint PID \(record.pid) is no longer alive, removing record")
                continue
            }

            do {
                let runtimeEngine = RuntimeEngine(
                    source: .localSocket(
                        name: record.appName,
                        identifier: .init(rawValue: "\(record.pid)"),
                        role: .client
                    )
                )
                try await runtimeEngine.connect()
                Self.logger.info("Reconnected to injected sandboxed app: \(record.appName, privacy: .public) (PID: \(record.pid))")
                attachedRuntimeEngines.append(runtimeEngine)
                observeRuntimeEngineState(runtimeEngine)
                aliveRecords.append(record)
            } catch {
                Self.logger.error("Failed to reconnect to injected sandboxed app \(record.appName, privacy: .public) (PID: \(record.pid)): \(error, privacy: .public)")
            }
        }

        // Update the persisted records to only contain alive entries
        saveInjectedSocketEndpointRecords(aliveRecords)
        rebuildSections()
        await waitForSharedCacheOwnersUpdate()
    }

    // MARK: - State Observation

    func observeRuntimeEngineState(_ runtimeEngine: RuntimeEngine) {
        // Each state hops to the main actor through its own `Task`, the way the
        // RxSwiftPlus `subscribeOnNextMainActor` this replaced did. The state
        // publisher emits from the engine's executor, and the hop is what keeps
        // every mutation below on the main actor.
        let stateObservationToken = runtimeEngine.statePublisher
            .sink { [weak self, weak runtimeEngine] state in
                Task { @MainActor [weak self, weak runtimeEngine] in
                    guard let self, let runtimeEngine else { return }
                    self.handleStateChange(state, of: runtimeEngine)
                }
            }
        // Keep the token per engine so `terminateRuntimeEngine` can cancel this
        // observation *before* it calls `stop()` on the engine — otherwise the
        // `.disconnected` that `stop()` emits re-enters termination and
        // double-fires the disconnect notification.
        stateObservationTokens[ObjectIdentifier(runtimeEngine)]?.cancel()
        stateObservationTokens[ObjectIdentifier(runtimeEngine)] = stateObservationToken
    }

    private func handleStateChange(_ state: RuntimeEngine.State, of runtimeEngine: RuntimeEngine) {
        switch state {
        case .initializing:
            #log(.info,"Initializing runtime engine: \(runtimeEngine.source.description, privacy: .public)")
        case .connecting:
            #log(.info,"Connecting to runtime engine: \(runtimeEngine.source.description, privacy: .public)")
        case .connected:
            #log(.info,"Connected to runtime engine: \(runtimeEngine.source.description, privacy: .public)")
            eventSubject.send(.engineConnected(runtimeEngine))
        case .disconnected(error: let error):
            if let error {
                #log(.error,"Disconnected from runtime engine: \(runtimeEngine.source.description, privacy: .public) with error: \(error, privacy: .public)")
            } else {
                #log(.info,"Disconnected from runtime engine: \(runtimeEngine.source.description, privacy: .public)")
            }

            let disconnectedHostID = runtimeEngine.hostInfo.hostID
            let disconnectedSource = runtimeEngine.source

            // An injected device payload dials one address and port forever and
            // cannot be handed another, so a dropped link must leave its
            // listener open — the socket server is already back in `accept()`
            // waiting for it. Tearing down here closed the only port it will
            // ever dial and stranded the target until it restarted.
            if case .injectedTCP = disconnectedSource,
               !Self.injectedDeviceEngineIsFinished(afterDisconnectWith: error) {
                #log(
                    .info,
                    "Keeping \(disconnectedSource.description, privacy: .public) listening for its payload to dial back in"
                )
                return
            }

            cleanupMirroredEnginesOnDisconnect(of: runtimeEngine)

            terminateRuntimeEngine(for: runtimeEngine.source, because: .connectionLost(error))

            // Only report the host as gone if it has fully vanished from the
            // sidebar. A direct Bonjour engine can drop while a forwarded
            // mirror of the same peer (received via a third-party Mac) keeps
            // the host visible — a "disconnected" notification then would
            // contradict what the user sees on screen.
            let stillReachable = runtimeEngineSections.contains { $0.hostID == disconnectedHostID }
            if !stillReachable {
                eventSubject.send(.hostDisconnected(source: disconnectedSource, error: error))
            }
        default:
            break
        }
    }

    /// Cleans up mirrored engines affected by a given engine's disconnect.
    ///
    /// Two distinct cases:
    ///
    /// 1. The disconnected engine IS itself a mirrored engine (its directTCP connection to a
    ///    proxy died). Remove only that specific entry; no peer-wide cleanup.
    ///
    /// 2. The disconnected engine is a direct peer (Bonjour client or system engine). The
    ///    peer can play either role in the topology, and we have to cover both:
    ///
    ///    - **Intermediate-node disconnect** — the peer was forwarding other hosts' engines
    ///      to us. Drop every mirror owned by the peer's route (`mirrorUpstream(of:)`),
    ///      including transitive entries (A → B → C, B disconnects → drop B's forwarded
    ///      mirror of C). Handled by `clearAllOwnedBy(upstream:)`.
    ///    - **Leaf-node disconnect** — the peer's own engines may have reached us via some
    ///      other forwarder, so they are owned by the forwarder's route. Drop every
    ///      mirror whose `engineID` prefix is `peer.hostID/` (A → B → C, C disconnects → drop
    ///      every mirror of C regardless of who forwarded it). Handled by
    ///      `clearAllWithHostID(hostID:)`.
    ///
    ///    Both run on every direct-peer disconnect — the disjoint match-keys mean the union
    ///    covers all topologies; the registry handles overlap gracefully (an entry removed
    ///    by the first call simply isn't seen by the second).
    private func cleanupMirroredEnginesOnDisconnect(of runtimeEngine: RuntimeEngine) {
        // Case 1: the disconnected engine is itself a mirrored entry.
        let ownMirrorRemovals = mirrorRegistry.clearOwnMirror(matching: runtimeEngine)
        if !ownMirrorRemovals.isEmpty {
            stopRemovedMirrors(ownMirrorRemovals)
            mirroredEngines = mirrorRegistry.engines
            return
        }

        // Case 2: direct peer disconnect — handle both intermediate and leaf topologies.
        //
        // What the peer forwarded is filed under its route (`mirrorUpstream(of:)`).
        // Both of its host identities are handed over too: `hostInfo.hostID` is the
        // device ID for a Bonjour route, while the peer's own engines are
        // namespaced under its instance ID, which `connectToBonjourEndpoint`
        // parked in `originChain[0]` when it opened the connection.
        let disconnectedHostID = runtimeEngine.hostInfo.hostID
        let allRemovals = mirrorRegistry.clearAllForDisconnectedPeer(
            upstream: Self.mirrorUpstream(of: runtimeEngine),
            hostID: disconnectedHostID,
            originInstanceID: runtimeEngine.originChain.first
        )
        stopRemovedMirrors(allRemovals)
        if !allRemovals.isEmpty {
            mirroredEngines = mirrorRegistry.engines
        }
    }

    /// Stops the mirrors the registry has let go of, after cancelling each
    /// one's state observation. Left in place, the `.disconnected` a mirror's
    /// `stop()` reports came back through `handleStateChange`, found the
    /// mirror no longer registered, and was taken for its whole host going
    /// away: every other mirror of that host was removed and stopped with it,
    /// though the host was still there and still forwarding them.
    private func stopRemovedMirrors(_ removals: [RuntimeEngineMirrorRegistry.ReconcileOutcome.Removal]) {
        for removal in removals {
            let stopped = removal.engine
            stateObservationTokens.removeValue(forKey: ObjectIdentifier(stopped))?.cancel()
            remoteIconDataByEngineID.removeValue(forKey: removal.engineID)
            Task { @MainActor in await stopped.stop() }
        }
    }

    // MARK: - Bonjour Heartbeat

    private func startBonjourHeartbeat(for runtimeEngine: RuntimeEngine) {
        let key = ObjectIdentifier(runtimeEngine)
        bonjourHeartbeatTasks[key]?.cancel()

        let task = Task { @MainActor [weak self, weak runtimeEngine] in
            var consecutiveFailures = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.bonjourHeartbeatInterval)
                guard !Task.isCancelled, let self, let runtimeEngine else { return }
                do {
                    let descriptors = try await runtimeEngine.requestEngineList(timeout: Self.bonjourHeartbeatTimeout)
                    consecutiveFailures = 0
                    if !descriptors.isEmpty {
                        self.handleEngineListChanged(descriptors, from: runtimeEngine)
                    }
                } catch {
                    consecutiveFailures += 1
                    #log(.info, category: .engineHeartbeat, "\(runtimeEngine.source.description, privacy: .public) failed (\(consecutiveFailures, privacy: .public)/\(Self.bonjourHeartbeatMaxConsecutiveFailures, privacy: .public)): \(error, privacy: .public)")
                    if consecutiveFailures >= Self.bonjourHeartbeatMaxConsecutiveFailures {
                        #log(.info, category: .engineHeartbeat, "\(runtimeEngine.source.description, privacy: .public) hit max failures, stopping engine")
                        await runtimeEngine.stop()
                        return
                    }
                }
            }
        }
        bonjourHeartbeatTasks[key] = task
    }

    private func stopBonjourHeartbeat(for runtimeEngine: RuntimeEngine) {
        let key = ObjectIdentifier(runtimeEngine)
        bonjourHeartbeatTasks.removeValue(forKey: key)?.cancel()
    }

    // MARK: - Remote Icons

    /// The icon bytes a mirrored engine's descriptor carried, or `nil`.
    ///
    /// Local engines never have an entry here: their icon comes from the
    /// running process, which is Launch Services territory and therefore the
    /// app layer's to resolve (`RuntimeEngineIconProvider`).
    public func remoteIconData(for engine: RuntimeEngine) -> Data? {
        remoteIconDataByEngineID[engine.engineID]
    }

    // MARK: - Engine Sharing (Server-Side)

    func buildEngineDescriptors() async -> [RuntimeRemoteEngineDescriptor] {
        #log(.debug, category: .engineMirroring, "buildEngineDescriptors called, runtimeEngines count: \(self.runtimeEngines.count, privacy: .public), proxyServers count: \(self.proxyServers.count, privacy: .public)")
        #log(.debug, category: .engineMirroring, "proxyServer keys: \(Array(self.proxyServers.keys).joined(separator: ", "), privacy: .public)")
        var descriptors: [RuntimeRemoteEngineDescriptor] = []
        for engine in runtimeEngines {
            let isBonjourServer = engine === bonjourServerEngine
            let localID = engine.source.identifier
            let hasProxy = proxyServers[localID] != nil
            #log(.debug, category: .engineMirroring, "engine: \(localID, privacy: .public), isBonjourServer: \(isBonjourServer, privacy: .public), hasProxy: \(hasProxy, privacy: .public)")
            guard !isBonjourServer else { continue }
            // A source kind that peers predating it cannot decode never goes on
            // the wire: `engineList` is one array, so one unreadable descriptor
            // costs the peer every engine in it — and then its heartbeat reads
            // the failure as a dead link and drops this Mac altogether. See
            // `RuntimeSource.isMirrorableToPeers`.
            guard engine.source.isMirrorableToPeers else {
                #log(.debug, category: .engineMirroring, "not advertising \(localID, privacy: .public): its source kind is not mirrorable")
                continue
            }
            guard let proxy = proxyServers[localID] else { continue }
            let globalID = "\(engine.hostInfo.hostID)/\(localID)"
            // Append our own instanceID to the origin chain so downstream peers
            // can detect cycles when the descriptor bounces back through us.
            let chainWithSelf = engine.originChain + [RuntimeNetworkBonjour.localInstanceID]
            let proxyHost = await proxy.host
            let proxyPort = await proxy.port
            let descriptor = RuntimeRemoteEngineDescriptor(
                engineID: globalID,
                source: engine.source,
                hostID: engine.hostInfo.hostID,
                // Empty for an engine with no stable identity of its own, which
                // is what a peer predating the field also sends — the receiver
                // handles both the same way.
                stableIdentity: engine.bookmarkScope.identityRawValue ?? "",
                hostName: engine.hostInfo.hostName,
                originChain: chainWithSelf,
                directTCPHost: proxyHost,
                directTCPPort: proxyPort,
                metadata: engine.hostInfo.metadata,
                iconData: await proxy.iconData()
            )
            #log(.debug, category: .engineMirroring, "built descriptor: \(globalID, privacy: .public) at \(proxyHost, privacy: .public):\(proxyPort, privacy: .public)")
            descriptors.append(descriptor)
        }
        #log(.debug, category: .engineMirroring, "buildEngineDescriptors returning \(descriptors.count, privacy: .public) descriptors")
        return descriptors
    }

    func startSharingEngines() {
        RuntimeEngine.engineListProvider = { [weak self] in
            guard let self else { return [] }
            return await self.buildEngineDescriptors()
        }

        RuntimeEngine.engineListChangedHandler = { [weak self] descriptors, engine in
            guard let self else { return }
            await MainActor.run {
                self.handleEngineListChanged(descriptors, from: engine)
            }
        }

        // Delivered synchronously from each `@Published` `willSet`, on the main
        // actor, which is where every mutation of these four collections
        // happens. The `Driver` this replaced behaved the same way on the main
        // thread; the emitted array is used rather than the stored properties
        // because `willSet` runs before the property changes.
        Publishers.CombineLatest4($systemRuntimeEngines, $attachedRuntimeEngines, $bonjourRuntimeEngines, $mirroredEngines)
            .map { $0 + $1 + $2 + $3.values.elements }
            .sink { [weak self] engines in
                guard let self else { return }
                let ids = engines.map { $0.source.identifier }
                #log(.debug, category: .engineIcon, "runtimeEngines emitted \(engines.count, privacy: .public) engines: \(ids.joined(separator: ", "), privacy: .public)")
                self.updateProxyServers(for: engines)
            }
            .store(in: &cancellables)

        // When a Bonjour client connects to our server, push the current engine list
        if let bonjourServerEngine {
            bonjourServerEngine.statePublisher
                .sink { [weak self] state in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .connected = state {
                            #log(.info,"Bonjour server client connected, pushing engine list")
                            let descriptors = await self.buildEngineDescriptors()
                            try? await bonjourServerEngine.pushEngineListChanged(descriptors)
                        }
                    }
                }
                .store(in: &cancellables)
        }
    }

    func updateProxyServers(for engines: [RuntimeEngine]) {
        #log(.debug, category: .engineMirroring, "updateProxyServers called with \(engines.count, privacy: .public) engines")
        let mirrorableEngines = engines.filter { $0 !== bonjourServerEngine && $0.source.isMirrorableToPeers }
        let currentIDs = Set(mirrorableEngines.map { $0.source.identifier })
        let existingIDs = Set(proxyServers.keys)

        // Remove proxy servers for engines that no longer exist
        for id in existingIDs.subtracting(currentIDs) {
            #log(.debug, category: .engineMirroring, "removing proxy server: \(id, privacy: .public)")
            let proxy = proxyServers.removeValue(forKey: id)
            Task.detached { await proxy?.stop() }
        }

        // Add proxy servers for new engines (non-blocking)
        for engine in mirrorableEngines {
            let id = engine.source.identifier
            guard !existingIDs.contains(id) else { continue }

            #log(.debug, category: .engineMirroring, "starting proxy server for: \(id, privacy: .public)")
            let proxy = RuntimeEngineProxyServer(engine: engine, identifier: id)
            proxyServers[id] = proxy

            // Start proxy off main actor to avoid blocking
            Task.detached { [weak self] in
                do {
                    try await proxy.start()
                } catch {
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        proxyServers.removeValue(forKey: id)
                    }
                    return
                }

                // Push updated engine list after proxy is ready
                guard let self else { return }
                #log(.debug, category: .engineIcon, "proxy \(id, privacy: .public) started, building descriptors to push...")
                let descriptors = await self.buildEngineDescriptors()
                #log(.debug, category: .engineIcon, "pushing \(descriptors.count, privacy: .public) descriptors after proxy \(id, privacy: .public) ready")
                if let bonjourServerEngine = await MainActor.run(body: { self.bonjourServerEngine }) {
                    let serverState = bonjourServerEngine.state
                    #log(.debug, category: .engineIcon, "bonjourServerEngine state: \(String(describing: serverState), privacy: .public)")
                    try? await bonjourServerEngine.pushEngineListChanged(descriptors)
                    #log(.debug, category: .engineIcon, "pushEngineListChanged completed")
                } else {
                    #log(.debug, category: .engineIcon, "bonjourServerEngine is nil, cannot push")
                }
            }
        }
    }

    // MARK: - Engine Mirroring (Client-Side)

    /// Owns the per-source dedup cache, ownership map, and the actual mirrored
    /// engine dictionary. All mutation goes through here so the reconcile rules
    /// can be exercised by unit tests without spinning up the full network stack.
    private let mirrorRegistry = RuntimeEngineMirrorRegistry()

    /// The key the registry files a peer's engine list under: the route it came
    /// over, never the host behind it. Every RuntimeViewer on one Mac advertises
    /// that Mac's device ID, which a Bonjour route takes for its
    /// `hostInfo.hostID`; filed under it, two of them overwrote each other's
    /// lists, and each push removed and rebuilt the other's mirrors
    /// (`Documentations/ResolvedIssues/2026-11-29-instances-on-one-mac-rebuild-each-others-mirrors.md`).
    /// A Bonjour route's source identifier names the peer's process.
    static func mirrorUpstream(of engine: RuntimeEngine) -> String {
        engine.source.identifier
    }

    func handleEngineListChanged(_ descriptors: [RuntimeRemoteEngineDescriptor], from engine: RuntimeEngine) {
        let upstream = Self.mirrorUpstream(of: engine)
        #log(.debug, category: .engineMirroring, "handleEngineListChanged called with \(descriptors.count, privacy: .public) descriptors from upstream=\(upstream, privacy: .public) (\(engine.source.description, privacy: .public))")

        for d in descriptors {
            #log(.debug, category: .engineMirroring, "  descriptor: \(d.engineID, privacy: .public) host:\(d.directTCPHost, privacy: .public) port:\(d.directTCPPort, privacy: .public) originChain:\(d.originChain.joined(separator: ","), privacy: .public)")
        }

        let outcome = mirrorRegistry.reconcile(
            descriptors: descriptors,
            fromUpstream: upstream,
            localInstanceID: RuntimeNetworkBonjour.localInstanceID,
            // The name this host advertises is also an identity of ours: a peer
            // that browsed us before our TXT record arrived recorded it — not
            // our instance ID — into its engine's origin chain, and old peers
            // keep forwarding that ghost forever.
            advertisedServiceName: RuntimeNetworkBonjour.localServiceName,
            engineFactory: { descriptor in
                let bookmarkScope = descriptor.bookmarkScope
                if descriptor.stableIdentity.isEmpty {
                    #log(.info, "Descriptor \(descriptor.engineID, privacy: .public) carries no bookmark scope identity; recovered \(String(describing: bookmarkScope), privacy: .public) from its source")
                }
                return RuntimeEngine(
                    source: .directTCP(
                        name: descriptor.source.description,
                        host: descriptor.directTCPHost,
                        port: descriptor.directTCPPort,
                        role: .client
                    ),
                    hostInfo: RuntimeHostInfo(
                        // The forwarder's own `hostID` for this engine, so a
                        // mirror shares a section with a direct route to the
                        // same host. `originChain.first` is the pre-`hostID`
                        // fallback, and only coincides with the host while a
                        // device runs a single installation.
                        hostID: descriptor.hostID.isEmpty ? (descriptor.originChain.first ?? "") : descriptor.hostID,
                        hostName: descriptor.hostName,
                        metadata: descriptor.metadata
                    ),
                    originChain: descriptor.originChain,
                    // Never derived from the mirror's own `directTCP` source:
                    // that host and port belong to a proxy assigned per
                    // session, so a scope built from it would change on every
                    // reconnect — the exact failure this type exists to stop.
                    bookmarkScope: bookmarkScope
                )
            }
        )

        switch outcome {
        case .skippedDuplicate:
            #log(.debug, category: .engineMirroring, "skipping duplicate descriptor set from \(upstream, privacy: .public)")
            return

        case .applied(let removed, let added):
            stopRemovedMirrors(removed)

            for addition in added {
                let mirroredEngine = addition.engine
                let descriptor = addition.descriptor
                observeRuntimeEngineState(mirroredEngine)

                // Stored before `mirroredEngines` is assigned below, so a
                // subscriber reacting to that assignment already finds it.
                if let iconData = descriptor.iconData {
                    remoteIconDataByEngineID[mirroredEngine.engineID] = iconData
                }

                Task { @MainActor in
                    do {
                        try await mirroredEngine.connect()
                    } catch {
                        #log(.error,"Failed to connect mirrored engine \(descriptor.engineID, privacy: .public): \(error, privacy: .public)")
                    }
                }
            }

            mirroredEngines = mirrorRegistry.engines
            rebuildSections()
        }
    }

    // MARK: - Section Building

    func rebuildSections() {
        var sections: [RuntimeEngineSection] = []
        var hostIDToIndex: [String: Int] = [:]

        for engine in runtimeEngines {
            // Hide Bonjour client engines that serve as management connections only.
            // Direct Bonjour engines (remotes without engine sharing) are shown in the UI.
            if bonjourRuntimeEngines.contains(where: { $0 === engine }),
               !directBonjourEngines.contains(ObjectIdentifier(engine)) { continue }
            let hostID = engine.hostInfo.hostID
            if let index = hostIDToIndex[hostID] {
                let section = sections[index]
                sections[index] = RuntimeEngineSection(
                    hostName: section.hostName,
                    hostID: section.hostID,
                    engines: section.engines + [engine]
                )
            } else {
                hostIDToIndex[hostID] = sections.count
                sections.append(RuntimeEngineSection(
                    hostName: engine.hostInfo.hostName,
                    hostID: hostID,
                    engines: [engine]
                ))
            }
        }

        sections = deduplicateForwardedMirrors(in: sections)

        let sectionSummary = sections.map { "\($0.hostName)(\($0.engines.count))" }.joined(separator: ", ")
        #log(.debug, category: .engineIcon, "rebuildSections: \(sections.count, privacy: .public) sections — \(sectionSummary, privacy: .public)")
        runtimeEngineSections = sections
        // Every change to the engine lists ends here, so this is where the
        // engines learn who they borrow from now.
        updateSharedCacheOwners()
    }

    // MARK: - Shared Cache Owners

    /// Gives every engine that can borrow shared cache images the owners it
    /// borrows from now — My Mac for every image a macOS process loads, the
    /// Mac Catalyst engine for the images built for Mac Catalyst alone — and
    /// takes them away from every other engine. The two owners borrow from
    /// each other; a process attached on this Mac borrows from both when it
    /// maps this process's shared cache (`RuntimeSharedCacheEligibility`).
    /// Nothing borrows while `sharesSharedCacheImages` is off, where this
    /// process cannot share its cache, or before My Mac is up.
    ///
    /// The engines are told in one task, after the previous update's: an
    /// engine must hear two updates in the order they were made.
    private func updateSharedCacheOwners() {
        let owners = currentSharedCacheOwners()
        let assignments = (systemRuntimeEngines + attachedRuntimeEngines + frameworkInstanceEngines).map { engine in
            (engine, owners.flatMap { isBorrowingEngine(engine) ? $0 : nil })
        }
        let previousUpdate = sharedCacheOwnersUpdate
        sharedCacheOwnersUpdate = Task {
            await previousUpdate?.value
            for (engine, engineOwners) in assignments {
                await engine.setSharedCacheOwners(engineOwners)
            }
        }
    }

    private func currentSharedCacheOwners() -> RuntimeSharedCacheOwners? {
        guard sharesSharedCacheImages,
              let sharedCachePartition,
              let localEngine = systemRuntimeEngines.first(where: { $0.source == .local })
        else { return nil }
        return RuntimeSharedCacheOwners(partition: sharedCachePartition, macOS: localEngine, macCatalyst: macCatalystRuntimeEngine)
    }

    private func isBorrowingEngine(_ engine: RuntimeEngine) -> Bool {
        if engine.source == .local || engine === macCatalystRuntimeEngine {
            return true
        }
        // The DriverKit dyld shared cache, kernelcache, and ExclaveKit dyld
        // shared cache are completely disjoint from macOS / Mac Catalyst's
        // dyld shared cache.
        if case .driverKitCache = engine.source {
            return false
        }
        if case .kernelCache = engine.source {
            return false
        }
        if case .exclaveKitCache = engine.source {
            return false
        }
        // A framework instance is a native process of this app on this Mac,
        // mapping this Mac's shared cache.
        if case .frameworkInstance = engine.source {
            return true
        }
        return sharedCacheEligibility.isEligible(engine.source)
    }

    /// Waits for the owners the engines were last given to reach them: an
    /// engine attached is handed back only once it has its owners, and tests
    /// wait here too.
    func waitForSharedCacheOwnersUpdate() async {
        await sharedCacheOwnersUpdate?.value
    }

    /// Drops mirrored engines that duplicate an entry the local app already reaches
    /// directly. The duplicates come in via the engine sharing protocol — e.g. a
    /// neighbouring Mac directly connects to an iPhone (or to another Mac that
    /// hadn't yet returned an engine list), wraps that connection as an engine, and
    /// forwards the descriptor to us. We then mirror it, producing a second entry
    /// under the same section with the same display name as the route we already
    /// hold ourselves.
    ///
    /// Doing this in the section-build step (instead of inside the mirror reconcile
    /// or as an evict on direct-connect) means `mirrorRegistry` keeps the alternate
    /// route around. If the local direct path drops, the mirror is still present in
    /// `mirroredEngines` and reappears on the very next `rebuildSections` call —
    /// no waiting for the upstream peer to re-push.
    ///
    /// `localRouteNames` is built from *all* of this host's local-route engines —
    /// including Bonjour client engines that `rebuildSections` hides as management
    /// connections — because forwarded mirrors of those exact connections are still
    /// what we need to suppress.
    private func deduplicateForwardedMirrors(in sections: [RuntimeEngineSection]) -> [RuntimeEngineSection] {
        return sections.map { section in
            let localRouteNames = Set(
                runtimeEngines
                    .filter { engine in
                        guard engine.hostInfo.hostID == section.hostID else { return false }
                        return systemRuntimeEngines.contains(where: { $0 === engine })
                            || attachedRuntimeEngines.contains(where: { $0 === engine })
                            || bonjourRuntimeEngines.contains(where: { $0 === engine })
                            || fileRuntimeEngines.contains(where: { $0 === engine })
                            || frameworkInstanceEngines.contains(where: { $0 === engine })
                    }
                    .map { $0.source.description }
            )
            guard !localRouteNames.isEmpty else { return section }

            let dedupedEngines = section.engines.filter { engine in
                // Always keep direct local routes that survived rebuildSections.
                if systemRuntimeEngines.contains(where: { $0 === engine })
                    || attachedRuntimeEngines.contains(where: { $0 === engine })
                    || bonjourRuntimeEngines.contains(where: { $0 === engine })
                    || fileRuntimeEngines.contains(where: { $0 === engine })
                    || frameworkInstanceEngines.contains(where: { $0 === engine }) {
                    return true
                }
                // A mirror with the same display name as a local route to this same
                // host is the same remote engine reached the long way round; drop it.
                return !localRouteNames.contains(engine.source.description)
            }

            guard dedupedEngines.count != section.engines.count else { return section }
            return RuntimeEngineSection(
                hostName: section.hostName,
                hostID: section.hostID,
                engines: dedupedEngines
            )
        }
    }
}

// MARK: - Files

/// Why the manager could not start a file engine.
public enum RuntimeFileEngineError: Error, LocalizedError, Sendable {
    /// This process embeds no file service to read the file in.
    case serviceUnavailable

    /// The file is read in this process, by an engine made with the images
    /// of the dependency cache it was first paired with, and cannot be
    /// paired with another.
    case dependencyCacheFixedInThisProcess

    public var errorDescription: String? {
        switch self {
        case .serviceUnavailable:
            "This process cannot read files: it embeds no file service."
        case .dependencyCacheFixedInThisProcess:
            "This file is read in this process and stays paired with the dependency cache it was opened with."
        }
    }
}

extension RuntimeEngineManager {
    /// Where a file engine's file is read.
    enum FileReading {
        /// In an instance of the app's file service, reached with the
        /// credential this returns. `nil` when the process embeds no file
        /// service, which ``RuntimeEngineManager/startReading(_:)`` reports as
        /// ``RuntimeFileEngineError/serviceUnavailable``.
        case inFileService(credential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?)

        /// In this process, by an engine made with `RuntimeEngine(reading:)`.
        /// The file is read before ``RuntimeEngineManager/startReading(_:)``
        /// returns, and the engine is never suspended nor paired with another
        /// dependency cache.
        case inThisProcess

        // `live` is in RuntimeEngineManager+PlatformServices.swift.
    }

    /// How the built-in DriverKit dyld shared cache engine is located and read.
    struct DriverKitCacheLaunching {
        /// Returns the `RuntimeFile` for this machine's DriverKit dyld shared
        /// cache, or `nil` when none is installed or readable.
        var locateCache: @Sendable () -> RuntimeFile?

        /// Credential for reading the cache in an instance of the app's file
        /// service; `nil` in a process without a file service (such as the
        /// standalone CLI host), where demand wakeup reads the cache in-process.
        var credential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?

        /// No built-in DriverKit cache engine (off macOS, or in tests that do
        /// not want one).
        static let unavailable = Self(locateCache: { nil }, credential: { _ in nil })

        // `live` is in RuntimeEngineManager+PlatformServices.swift.
    }

    /// How the built-in Kernel cache engine is located and read.
    struct KernelCacheLaunching {
        /// Returns the `RuntimeFile` for this machine's active boot
        /// kernelcache, or `nil` when unavailable (including all open-source
        /// builds) or unreadable.
        var locateCache: @Sendable () -> RuntimeFile?

        /// Credential for reading the cache in an instance of the app's file
        /// service; `nil` in a process without a file service (such as the
        /// standalone CLI host), where demand wakeup reads the cache in-process.
        var credential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?

        /// No built-in Kernel cache engine (off macOS, in open-source builds,
        /// or in tests that do not want one).
        static let unavailable = Self(locateCache: { nil }, credential: { _ in nil })

        // `live` is in RuntimeEngineManager+PlatformServices.swift.
    }

    /// How the built-in ExclaveKit dyld shared cache engine is located and read.
    struct ExclaveKitCacheLaunching {
        /// Returns the `RuntimeFile` for this machine's ExclaveKit dyld shared
        /// cache, or `nil` when unavailable (including all open-source builds
        /// and Macs without an ExclaveOS Cryptex volume) or unreadable.
        var locateCache: @Sendable () -> RuntimeFile?

        /// Credential for reading the cache in an instance of the app's file
        /// service; `nil` in a process without a file service (such as the
        /// standalone CLI host), where demand wakeup reads the cache in-process.
        var credential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?

        /// No built-in ExclaveKit cache engine (off macOS, in open-source
        /// builds, on Macs without ExclaveOS, or in tests that do not want one).
        static let unavailable = Self(locateCache: { nil }, credential: { _ in nil })

        // `live` is in RuntimeEngineManager+PlatformServices.swift.
    }
}

/// File engines: one per file opened from disk, listed together under
/// ``RuntimeViewerCore/RuntimeHostInfo/files``. On the Mac each reads its
/// file in an instance of the app's file service of its own; elsewhere the
/// file is read in this process (``FileReading``).
///
/// A file engine is never mirrored to peers and never shared through a
/// proxy server: its source does not cross the wire, and the engine-sharing
/// pipeline only watches the other four groups.
extension RuntimeEngineManager {
    /// Starts reading `file` and returns the engine that reads it, listed:
    /// the one already listed for its URL — woken if it was suspended,
    /// started over if `file` pairs it with another dependency cache — or a
    /// new one.
    ///
    /// In the file service, an instance reads the file in the background and
    /// this returns at once; ``waitUntilFileIsRead(by:)`` waits for it. Until
    /// then the engine forwards every request to a process that has not
    /// answered yet, so a request fails rather than being answered here,
    /// which is what lets a window open on the engine before its file is
    /// read. A new engine whose file cannot be read is taken off the list
    /// again; a listed one is suspended, so asking for it again reads the
    /// file again.
    ///
    /// In this process, the file is read before this returns, and an engine
    /// is listed only once it has read it. A file that cannot be read throws
    /// and lists nothing; pairing a listed file with another dependency cache
    /// throws ``RuntimeFileEngineError/dependencyCacheFixedInThisProcess``.
    ///
    /// Throws ``RuntimeFileEngineError/serviceUnavailable`` in a process
    /// that reads in a file service but embeds none.
    public func startReading(_ file: RuntimeFile) async throws -> RuntimeEngine {
        if let listedEngine = fileRuntimeEngines.first(where: { $0.source == file.source }) {
            if filesByEngineID[listedEngine.engineID] != file {
                guard case .inFileService = fileReading else {
                    throw RuntimeFileEngineError.dependencyCacheFixedInThisProcess
                }
                // Another pairing is another set of images: the instance reading
                // the old one has to go, and a new one reads the file again.
                #log(.info, "Starting \(file.displayName, privacy: .public) over with another dependency cache")
                filesByEngineID[listedEngine.engineID] = file
                await suspendFileEngine(listedEngine)
            }
            if needsFileEngineResume(listedEngine) {
                try startResuming(listedEngine)
            }
            return listedEngine
        }

        let fileServiceCredential: @MainActor (RuntimeFile) throws -> RuntimeConnectionCredential?
        switch fileReading {
        case .inFileService(let credential):
            fileServiceCredential = credential
        case .inThisProcess:
            return try await readInThisProcess(file)
        }

        guard let credential = try fileServiceCredential(file) else {
            throw RuntimeFileEngineError.serviceUnavailable
        }
        // A `.file` engine made this way forwards from the start: nothing a
        // window asks before the instance answers is answered from this
        // process's images.
        let engine = RuntimeEngine(source: file.source, hostInfo: .files, originChain: [RuntimeNetworkBonjour.localInstanceID])
        filesByEngineID[engine.engineID] = file
        fileRuntimeEngines.append(engine)
        rebuildSections()
        startReadingFile(by: engine, with: credential, isFirstRead: true)
        #log(.info, "Reading \(file.displayName, privacy: .public) from disk")
        return engine
    }

    /// Reads `file` in this process and lists the engine that read it. A
    /// second request for the file while it is being read waits for the same
    /// read, then goes through ``startReading(_:)`` again, which finds the
    /// engine listed.
    private func readInThisProcess(_ file: RuntimeFile) async throws -> RuntimeEngine {
        if let readUnderWay = inProcessFileReadsBySource[file.source] {
            _ = try await readUnderWay.value
            return try await startReading(file)
        }
        let read = Task { @MainActor in
            defer { self.inProcessFileReadsBySource.removeValue(forKey: file.source) }
            // Parsing the file's headers, and its paired cache's, is the slow
            // part: off the main actor.
            let engine = try await Task.detached(priority: .userInitiated) {
                try RuntimeEngine(reading: file, hostInfo: .files)
            }.value
            do {
                try await engine.connect()
            } catch {
                await engine.stop()
                throw error
            }
            self.filesByEngineID[engine.engineID] = file
            self.fileRuntimeEngines.append(engine)
            // Already read: whoever waits on it returns at once.
            self.fileReadsByEngineID[engine.engineID] = Task {}
            self.rebuildSections()
            #log(.info, "Read \(file.displayName, privacy: .public) from disk in this process")
            return engine
        }
        inProcessFileReadsBySource[file.source] = read
        do {
            return try await read.value
        } catch {
            #log(.error, "Could not read \(file.displayName, privacy: .public) from disk: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    /// Waits until `engine`'s process has read its file, and throws why it
    /// could not: the service's reason, or why the service could not be
    /// reached. Returns at once when the file is read already, and for an
    /// engine that reads no file.
    public func waitUntilFileIsRead(by engine: RuntimeEngine) async throws {
        try await fileReadsByEngineID[engine.engineID]?.value
    }

    /// The engine reading `file`, once it has read it:
    /// ``startReading(_:)``, then ``waitUntilFileIsRead(by:)``.
    public func runtimeEngine(reading file: RuntimeFile) async throws -> RuntimeEngine {
        let engine = try await startReading(file)
        try await waitUntilFileIsRead(by: engine)
        return engine
    }

    private func isFileBackedEngine(_ engine: RuntimeEngine) -> Bool {
        fileRuntimeEngines.contains(where: { $0 === engine }) || isOnDemandSystemCacheEngine(engine)
    }

    /// The file `engine` reads, when it is a file-backed engine this manager
    /// lists (an opened file engine or a built-in on-demand system cache engine).
    public func file(of engine: RuntimeEngine) -> RuntimeFile? {
        guard isFileBackedEngine(engine) else { return nil }
        return filesByEngineID[engine.engineID]
    }

    /// Whether `engine` is a file-backed engine whose process was let go (or
    /// has not been started yet). Never for a file read in this process.
    public func isFileEngineSuspended(_ engine: RuntimeEngine) -> Bool {
        suspendedFileEngineIDs.contains(engine.engineID)
    }

    /// Whether `engine` is a file-backed engine that needs to be started in a
    /// new file service instance before serving requests: either explicitly
    /// suspended (even if an earlier read is still draining ahead of the queued
    /// stop), or disconnected after its file service exited unexpectedly with
    /// no read already queued or in flight.
    public func needsFileEngineResume(_ engine: RuntimeEngine) -> Bool {
        if isFileEngineSuspended(engine) { return true }
        guard isFileBackedEngine(engine),
              inFlightFileReadGenerationsByEngineID[engine.engineID] == nil
        else { return false }
        if case .disconnected = engine.state {
            return true
        }
        return false
    }

    /// Lets a file-backed engine's process exit, and the memory of the parsed
    /// file with it. The engine stops but stays listed, the same object:
    /// ``beginResumingFileEngine(_:)``, ``resumeFileEngine(_:)``, or
    /// ``startReading(_:)`` with its file starts it again, reading the file
    /// anew. A read still under way finishes first. No-op for an engine that is
    /// not file-backed, already suspended, holding an active CLI demand lease,
    /// or read in this process — there is no process to let go.
    public func suspendFileEngine(_ engine: RuntimeEngine) async {
        guard isFileBackedEngine(engine),
              !suspendedFileEngineIDs.contains(engine.engineID)
        else { return }
        if isOnDemandSystemCacheEngine(engine) {
            // Standalone CLI hosts read built-in system caches in-process
            // (`state == .localOnly`), where there is no file service process
            // to stop. Never suspend while a CLI demand lease is active.
            // Checked synchronously so `suspendedFileEngineIDs` is updated
            // without yielding the main actor.
            guard engine.state != .localOnly, !hasActiveOnDemandCacheDemand(for: engine) else { return }
        } else {
            guard case .inFileService = fileReading else { return }
        }
        suspendedFileEngineIDs.insert(engine.engineID)
        // Any in-flight read is now superseded by the queued stop below and
        // will not leave the engine running.
        inFlightFileReadGenerationsByEngineID.removeValue(forKey: engine.engineID)
        await enqueueFileEngineOperation(on: engine) {
            await engine.stop()
        }.value
        #log(.info, "Suspended the file engine \(engine.source.description, privacy: .public)")
    }

    /// Starts a suspended or disconnected file-backed engine (a file engine or
    /// a built-in on-demand system cache engine) again in a new instance of the
    /// file service, without waiting for the read to finish.
    /// ``waitUntilFileIsRead(by:)`` waits for it. No-op when the engine is
    /// already running or connecting.
    public func beginResumingFileEngine(_ engine: RuntimeEngine) throws {
        try startResuming(engine)
    }

    /// Starts a suspended or disconnected file-backed engine again, in a new
    /// instance of the file service, which reads its file anew, and waits until
    /// it has. No-op when already running.
    public func resumeFileEngine(_ engine: RuntimeEngine) async throws {
        try startResuming(engine)
        try await waitUntilFileIsRead(by: engine)
    }

    /// Acquires an on-demand lease on the built-in system cache engine for
    /// `source` (`.driverKitCache`, `.kernelCache`, or `.exclaveKitCache`),
    /// waking its file service instance in the app (or reading the cache
    /// in-process in a standalone CLI host) and holding off idle suspension
    /// until the caller invokes ``endOnDemandCacheDemand(for:)``.
    ///
    /// Returns `nil` when this machine has no registered engine for `source`
    /// (in which case no lease is held). On error, the lease is rolled back
    /// before rethrowing.
    public func beginOnDemandCacheDemand(for source: RuntimeSource) async throws -> RuntimeEngine? {
        guard let initialEngine = onDemandSystemCacheEnginesBySource[source] else { return nil }
        activeOnDemandCacheDemandCountBySource[source, default: 0] += 1
        onDemandSystemCacheDemandActivitySubject.send(.began(initialEngine))
        do {
            guard let readyEngine = try await ensureOnDemandSystemCacheEngineReady(for: source) else {
                releaseOnDemandCacheDemandCount(for: initialEngine)
                return nil
            }
            if readyEngine !== initialEngine {
                onDemandSystemCacheDemandActivitySubject.send(.began(readyEngine))
            }
            return readyEngine
        } catch {
            releaseOnDemandCacheDemandCount(for: onDemandSystemCacheEnginesBySource[source] ?? initialEngine)
            throw error
        }
    }

    /// Releases one on-demand lease previously obtained from
    /// ``beginOnDemandCacheDemand(for:)``. When the last active lease ends in a
    /// file-service host, notifies `RuntimeFileEngineParking` to start the
    /// idle grace period if no window occupies the engine.
    public func endOnDemandCacheDemand(for engine: RuntimeEngine) {
        releaseOnDemandCacheDemandCount(for: engine)
    }

    /// Convenience one-shot wakeup for callers without an explicit end scope:
    /// wakes the built-in system cache engine for `source` and immediately
    /// schedules idle parking once no document or other demand holds it.
    public func prepareOnDemandCacheEngine(for source: RuntimeSource) async throws -> RuntimeEngine? {
        guard let engine = try await beginOnDemandCacheDemand(for: source) else { return nil }
        endOnDemandCacheDemand(for: engine)
        return engine
    }

    /// DriverKit-specific convenience for ``beginOnDemandCacheDemand(for:)``.
    public func beginDriverKitCacheDemand() async throws -> RuntimeEngine? {
        try await beginOnDemandCacheDemand(for: .driverKitCache)
    }

    /// DriverKit-specific convenience for ``endOnDemandCacheDemand(for:)``.
    public func endDriverKitCacheDemand(for engine: RuntimeEngine) {
        endOnDemandCacheDemand(for: engine)
    }

    /// DriverKit-specific convenience for ``prepareOnDemandCacheEngine(for:)``.
    public func prepareDriverKitCacheEngine() async throws -> RuntimeEngine? {
        try await prepareOnDemandCacheEngine(for: .driverKitCache)
    }

    /// Kernel-cache convenience for ``beginOnDemandCacheDemand(for:)``.
    public func beginKernelCacheDemand() async throws -> RuntimeEngine? {
        try await beginOnDemandCacheDemand(for: .kernelCache)
    }

    /// Kernel-cache convenience for ``endOnDemandCacheDemand(for:)``.
    public func endKernelCacheDemand(for engine: RuntimeEngine) {
        endOnDemandCacheDemand(for: engine)
    }

    /// Kernel-cache convenience for ``prepareOnDemandCacheEngine(for:)``.
    public func prepareKernelCacheEngine() async throws -> RuntimeEngine? {
        try await prepareOnDemandCacheEngine(for: .kernelCache)
    }

    /// ExclaveKit-cache convenience for ``beginOnDemandCacheDemand(for:)``.
    public func beginExclaveKitCacheDemand() async throws -> RuntimeEngine? {
        try await beginOnDemandCacheDemand(for: .exclaveKitCache)
    }

    /// ExclaveKit-cache convenience for ``endOnDemandCacheDemand(for:)``.
    public func endExclaveKitCacheDemand(for engine: RuntimeEngine) {
        endOnDemandCacheDemand(for: engine)
    }

    /// ExclaveKit-cache convenience for ``prepareOnDemandCacheEngine(for:)``.
    public func prepareExclaveKitCacheEngine() async throws -> RuntimeEngine? {
        try await prepareOnDemandCacheEngine(for: .exclaveKitCache)
    }

    private func releaseOnDemandCacheDemandCount(for engine: RuntimeEngine) {
        let source = engine.source
        let currentCount = activeOnDemandCacheDemandCountBySource[source] ?? 0
        guard currentCount > 0 else { return }
        let updatedCount = currentCount - 1
        activeOnDemandCacheDemandCountBySource[source] = updatedCount
        if updatedCount == 0,
           onDemandSystemCacheEnginesBySource[source] === engine,
           engine.state != .localOnly,
           !isFileEngineSuspended(engine) {
            onDemandSystemCacheDemandActivitySubject.send(.ended(engine))
        }
    }

    private func ensureOnDemandSystemCacheEngineReady(for source: RuntimeSource) async throws -> RuntimeEngine? {
        var recoveryAttempts = 0
        while true {
            try Task.checkCancellation()
            if let readUnderWay = inProcessOnDemandCacheReadTasksBySource[source] {
                return try await readUnderWay.value
            }
            guard let engine = onDemandSystemCacheEnginesBySource[source],
                  let file = filesByEngineID[engine.engineID]
            else { return nil }

            // Already read in-process (standalone CLI host).
            if engine.state == .localOnly {
                return engine
            }

            // Already running in the file service with no suspend or newer read queued.
            if engine.state.isReady,
               !isFileEngineSuspended(engine),
               inFlightFileReadGenerationsByEngineID[engine.engineID] == nil {
                return engine
            }

            // Another caller already queued or started a non-superseded
            // file-service read for this engine: wait on that same read and
            // re-evaluate in the loop so concurrent waiters share any single
            // recovery read if the connection drops right after handshake.
            if !isFileEngineSuspended(engine),
               inFlightFileReadGenerationsByEngineID[engine.engineID] != nil {
                try await waitUntilFileIsRead(by: engine)
                guard onDemandSystemCacheEnginesBySource[source] === engine else {
                    await engine.stop()
                    throw CancellationError()
                }
                continue
            }

            // Suspended (including a suspend queued behind an earlier read), or
            // disconnected after an unexpected file service exit: try the
            // embedded file service first (app host).
            if let credential = try onDemandCacheCredential(for: source, file: file) {
                recoveryAttempts += 1
                guard recoveryAttempts <= 3 else {
                    throw RuntimeFileEngineError.serviceUnavailable
                }
                let stopsExistingConnection = !isFileEngineSuspended(engine)
                suspendedFileEngineIDs.remove(engine.engineID)
                startReadingFile(
                    by: engine,
                    with: credential,
                    isFirstRead: false,
                    stopsExistingConnection: stopsExistingConnection
                )
                #log(.info, "Waking \(source.description, privacy: .public) in the file service on demand")
                try await waitUntilFileIsRead(by: engine)
                guard onDemandSystemCacheEnginesBySource[source] === engine else {
                    await engine.stop()
                    throw CancellationError()
                }
                continue
            }

            // Standalone CLI host (no embedded file service): read once in-process
            // keeping the placeholder's `engineID` so earlier `sources` output stays
            // valid, then replace the placeholder in `systemRuntimeEngines`.
            let placeholderEngineID = engine.engineID
            let readTask = Task { @MainActor in
                defer { self.inProcessOnDemandCacheReadTasksBySource.removeValue(forKey: source) }
                let readyEngine = try await Task.detached(priority: .userInitiated) {
                    try RuntimeEngine(reading: file, source: source, engineID: placeholderEngineID)
                }.value
                guard !Task.isCancelled, self.onDemandSystemCacheEnginesBySource[source] === engine else {
                    await readyEngine.stop()
                    throw CancellationError()
                }
                do {
                    try await readyEngine.connect()
                } catch {
                    await readyEngine.stop()
                    throw error
                }
                guard !Task.isCancelled,
                      self.onDemandSystemCacheEnginesBySource[source] === engine,
                      let existingIndex = self.systemRuntimeEngines.firstIndex(where: { $0 === engine })
                else {
                    await readyEngine.stop()
                    throw CancellationError()
                }
                self.systemRuntimeEngines[existingIndex] = readyEngine
                self.suspendedFileEngineIDs.remove(engine.engineID)
                self.lastFileEngineOperationsByEngineID.removeValue(forKey: engine.engineID)
                self.inFlightFileReadGenerationsByEngineID.removeValue(forKey: engine.engineID)
                self.onDemandSystemCacheEnginesBySource[source] = readyEngine
                self.filesByEngineID[readyEngine.engineID] = file
                self.fileReadsByEngineID[readyEngine.engineID] = Task {}
                self.rebuildSections()
                #log(.info, "Loaded \(source.description, privacy: .public) in this process on demand")
                return readyEngine
            }
            inProcessOnDemandCacheReadTasksBySource[source] = readTask
            return try await readTask.value
        }
    }

    private func startResuming(_ engine: RuntimeEngine) throws {
        guard needsFileEngineResume(engine),
              let file = filesByEngineID[engine.engineID]
        else { return }
        let credential: RuntimeConnectionCredential?
        if isOnDemandSystemCacheEngine(engine) {
            credential = try onDemandCacheCredential(for: engine.source, file: file)
        } else if case .inFileService(let fileServiceCredential) = fileReading {
            credential = try fileServiceCredential(file)
        } else {
            return
        }
        guard let credential else {
            throw RuntimeFileEngineError.serviceUnavailable
        }
        let stopsExistingConnection = !isFileEngineSuspended(engine)
        suspendedFileEngineIDs.remove(engine.engineID)
        startReadingFile(
            by: engine,
            with: credential,
            isFirstRead: false,
            stopsExistingConnection: stopsExistingConnection
        )
        #log(.info, "Resuming the file engine \(engine.source.description, privacy: .public)")
    }

    /// Connects `engine` to the instance `credential` starts, which reads the
    /// engine's file, once whatever was started on the engine before has
    /// finished. When the instance cannot read it, a first read takes the
    /// engine off the list — no window ever showed anything of it — and a
    /// later one suspends it.
    private func startReadingFile(
        by engine: RuntimeEngine,
        with credential: RuntimeConnectionCredential,
        isFirstRead: Bool,
        stopsExistingConnection: Bool = false
    ) {
        nextFileReadGeneration &+= 1
        let generation = nextFileReadGeneration
        inFlightFileReadGenerationsByEngineID[engine.engineID] = generation
        let previousOperation = lastFileEngineOperationsByEngineID[engine.engineID]
        let read = Task { @MainActor in
            defer {
                if self.inFlightFileReadGenerationsByEngineID[engine.engineID] == generation {
                    self.inFlightFileReadGenerationsByEngineID.removeValue(forKey: engine.engineID)
                }
            }
            await previousOperation?.value
            guard self.isFileBackedEngine(engine) else {
                await engine.stop()
                throw CancellationError()
            }
            if stopsExistingConnection {
                // Stop the previous disconnected XPC connection (and any pending
                // reattach task) before replacing it with a fresh instance.
                await engine.stop()
                guard self.isFileBackedEngine(engine) else {
                    throw CancellationError()
                }
            }
            do {
                try await engine.connect(credential: credential)
            } catch {
                await self.fileReadFailed(by: engine, isFirstRead: isFirstRead, generation: generation, error: error)
                throw error
            }
            guard self.isFileBackedEngine(engine) else {
                await engine.stop()
                throw CancellationError()
            }
        }
        fileReadsByEngineID[engine.engineID] = read
        lastFileEngineOperationsByEngineID[engine.engineID] = Task { _ = await read.result }
    }

    private func fileReadFailed(
        by engine: RuntimeEngine,
        isFirstRead: Bool,
        generation: UInt64,
        error: any Error
    ) async {
        #log(.error, "Could not read \(engine.source.description, privacy: .public) from disk: \(error.localizedDescription, privacy: .public)")
        // Terminated while it was reading: nothing is left to undo.
        guard isFileBackedEngine(engine) else { return }
        // If a newer suspend or resume already superseded this read, only stop
        // this failed attempt so the queued operation still determines state.
        if inFlightFileReadGenerationsByEngineID[engine.engineID] == generation {
            if isFirstRead, !isOnDemandSystemCacheEngine(engine) {
                // The failed read stays behind for whoever still waits on it.
                fileRuntimeEngines.removeAll { $0 === engine }
                filesByEngineID.removeValue(forKey: engine.engineID)
                suspendedFileEngineIDs.remove(engine.engineID)
                lastFileEngineOperationsByEngineID.removeValue(forKey: engine.engineID)
                inFlightFileReadGenerationsByEngineID.removeValue(forKey: engine.engineID)
                rebuildSections()
            } else {
                suspendedFileEngineIDs.insert(engine.engineID)
                inFlightFileReadGenerationsByEngineID.removeValue(forKey: engine.engineID)
            }
        }
        await engine.stop()
    }

    /// Runs `operation` on `engine` after whatever was started on it before.
    @discardableResult
    private func enqueueFileEngineOperation(on engine: RuntimeEngine, _ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previousOperation = lastFileEngineOperationsByEngineID[engine.engineID]
        let task = Task { @MainActor in
            await previousOperation?.value
            await operation()
        }
        lastFileEngineOperationsByEngineID[engine.engineID] = task
        return task
    }
}

// MARK: - Dependencies

@MainActor
extension DependencyValues {
    /// The process-wide manager, configured as the app wants it. A headless
    /// process overrides this at its entry point with
    /// `prepareDependencies { $0.runtimeEngineManager = RuntimeEngineManager(configuration: .headlessHost) }`.
    @DependencyEntry(liveValue: MainActor.assumeIsolated { RuntimeEngineManager.shared })
    public var runtimeEngineManager: RuntimeEngineManager
}

// MARK: - Log Categories

// `#log(category:)` logs to each category and names it in front of each message: `[EngineMirroring] …`.
private extension LogCategory {
    static let engineMirroring = LogCategory("EngineMirroring", prefixesMessages: true)
    static let engineIcon = LogCategory("EngineIcon", prefixesMessages: true)
    static let engineHeartbeat = LogCategory("EngineHeartbeat", prefixesMessages: true)
}

// MARK: - Framework Instances

/// Why the manager could not start a framework instance.
public enum RuntimeFrameworkInstanceError: Error, LocalizedError, Sendable {
    /// This process embeds no framework service to load frameworks in.
    case serviceUnavailable

    public var errorDescription: String? {
        switch self {
        case .serviceUnavailable:
            "This process cannot load frameworks in an instance of their own: it embeds no framework service."
        }
    }
}

extension RuntimeEngineManager {
    /// Where a framework instance runs.
    struct FrameworkInstanceLaunching {
        /// What the engine of an instance connects with — an instance of the
        /// app's framework service of its own — or `nil` when the process
        /// embeds none, which ``RuntimeEngineManager/startFrameworkInstance(_:)``
        /// reports as ``RuntimeFrameworkInstanceError/serviceUnavailable``.
        var credential: @MainActor (RuntimeFrameworkInstance) throws -> RuntimeConnectionCredential?

        /// No framework service: off the Mac, where no XPC service is embedded.
        static let unavailable = FrameworkInstanceLaunching { _ in nil }

        // `live` is in RuntimeEngineManager+PlatformServices.swift.
    }
}

/// Framework instances: one per Load Frameworks on My Mac, each an instance
/// of the app's framework service of its own, listed together under
/// ``RuntimeViewerCore/RuntimeHostInfo/frameworkInstances`` while it lives.
///
/// Like a file engine, a framework instance is never mirrored to peers and
/// never shared through a proxy server, and it borrows the shared cache's
/// images from My Mac. Unlike one, it is never suspended: what was loaded into
/// it ran, and starting it again would run it again, so it ends — through
/// ``terminateFrameworkInstance(_:)`` — once no window is left on it.
extension RuntimeEngineManager {
    /// Starts an instance of the framework service for `instance` and lists
    /// its engine. Returns at once; ``waitUntilFrameworkInstanceIsReady(_:)``
    /// waits for the instance to answer. Until it does the engine forwards
    /// every request to it, so a request fails rather than being answered from
    /// this process's images. An instance that never answers is taken off the
    /// list again.
    ///
    /// Throws ``RuntimeFrameworkInstanceError/serviceUnavailable`` in a
    /// process that embeds no framework service.
    public func startFrameworkInstance(_ instance: RuntimeFrameworkInstance) throws -> RuntimeEngine {
        guard let credential = try frameworkInstanceLaunching.credential(instance) else {
            throw RuntimeFrameworkInstanceError.serviceUnavailable
        }
        let engine = RuntimeEngine(source: instance.source, hostInfo: .frameworkInstances, originChain: [RuntimeNetworkBonjour.localInstanceID])
        frameworkInstanceEngines.append(engine)
        rebuildSections()
        frameworkInstanceConnectionsByEngineID[engine.engineID] = Task { @MainActor in
            do {
                try await engine.connect(credential: credential)
            } catch {
                await self.frameworkInstanceFailedToStart(engine, error: error)
                throw error
            }
        }
        #log(.info, "Starting the framework instance \(instance.name, privacy: .public)")
        return engine
    }

    /// Waits until the instance behind `engine` answered its first connection;
    /// throws what kept it from answering.
    public func waitUntilFrameworkInstanceIsReady(_ engine: RuntimeEngine) async throws {
        guard let connection = frameworkInstanceConnectionsByEngineID[engine.engineID] else { return }
        try await connection.value
    }

    /// Takes the engine of a framework instance off the list and stops it;
    /// the instance exits once its client has gone, unloading what was loaded
    /// into it. Does nothing for any other engine.
    public func terminateFrameworkInstance(_ engine: RuntimeEngine) {
        guard frameworkInstanceEngines.contains(where: { $0 === engine }) else { return }
        #log(.info, "Ending the framework instance \(engine.source.description, privacy: .public)")
        terminateRuntimeEngine(for: engine.source, because: .requested)
    }

    private func frameworkInstanceFailedToStart(_ engine: RuntimeEngine, error: any Error) async {
        #log(.error, "Could not start the framework instance \(engine.source.description, privacy: .public): \(error.localizedDescription, privacy: .public)")
        // Terminated while it was starting: nothing is left to undo.
        guard frameworkInstanceEngines.contains(where: { $0 === engine }) else { return }
        frameworkInstanceEngines.removeAll { $0 === engine }
        rebuildSections()
        await engine.stop()
    }
}
