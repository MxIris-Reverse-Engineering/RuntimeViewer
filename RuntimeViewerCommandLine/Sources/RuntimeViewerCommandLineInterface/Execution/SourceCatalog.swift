import Combine
import Foundation
import RuntimeViewerCore
import RuntimeViewerCommunication
#if os(macOS)
import RuntimeViewerEngineManagement
#endif

/// The engines of one host (this Mac, a device, a peer), as the app's source
/// switcher groups them.
public struct SourceCatalogSection: Sendable {
    public var hostIdentifier: String
    public var hostName: String
    public var engines: [RuntimeEngine]

    public init(hostIdentifier: String, hostName: String, engines: [RuntimeEngine]) {
        self.hostIdentifier = hostIdentifier
        self.hostName = hostName
        self.engines = engines
    }
}

/// What a `RuntimeEngineManager` holds at one instant: its four engine groups
/// and the sections it built from them.
///
/// A value, so the lookup rules in ``EngineManagerSourceResolver`` are
/// functions of it and can be tested with engines that never connect.
public struct SourceCatalogSnapshot: Sendable {
    public var systemEngines: [RuntimeEngine]
    public var attachedEngines: [RuntimeEngine]
    public var bonjourEngines: [RuntimeEngine]
    public var mirroredEngines: [RuntimeEngine]
    /// Grouped by host, with management-only Bonjour connections left out —
    /// what `sources` prints.
    public var sections: [SourceCatalogSection]
    /// Why the Mac Catalyst runtime is missing, when the manager reported it.
    public var catalystHelperFailure: String?

    public init(
        systemEngines: [RuntimeEngine] = [],
        attachedEngines: [RuntimeEngine] = [],
        bonjourEngines: [RuntimeEngine] = [],
        mirroredEngines: [RuntimeEngine] = [],
        sections: [SourceCatalogSection] = [],
        catalystHelperFailure: String? = nil
    ) {
        self.systemEngines = systemEngines
        self.attachedEngines = attachedEngines
        self.bonjourEngines = bonjourEngines
        self.mirroredEngines = mirroredEngines
        self.sections = sections
        self.catalystHelperFailure = catalystHelperFailure
    }

    /// Every engine, including the Bonjour connections the sections hide.
    public var allEngines: [RuntimeEngine] {
        systemEngines + attachedEngines + bonjourEngines + mirroredEngines
    }
}

/// Where ``EngineManagerSourceResolver`` reads engines from and hands
/// terminations to. The manager in production; a fixed snapshot in tests.
public protocol SourceCatalog: Sendable {
    @MainActor func snapshot() -> SourceCatalogSnapshot

    /// Drops an engine the catalog holds: an attached process or a Bonjour peer.
    @MainActor func terminate(_ engine: RuntimeEngine)

    /// Prepares an on-demand engine (such as the DriverKit, Kernel, or
    /// ExclaveKit cache) for a one-shot call without holding an active lease.
    @MainActor func prepare(_ engine: RuntimeEngine) async throws -> RuntimeEngine

    /// Prepares an on-demand engine and holds an active lease so idle parking
    /// cannot suspend it until ``endUsing(_:)`` is called.
    @MainActor func beginUsing(_ engine: RuntimeEngine) async throws -> RuntimeEngine

    /// Releases a lease obtained from ``beginUsing(_:)``.
    @MainActor func endUsing(_ engine: RuntimeEngine)
}

extension SourceCatalog {
    @MainActor
    public func prepare(_ engine: RuntimeEngine) async throws -> RuntimeEngine {
        engine
    }

    @MainActor
    public func beginUsing(_ engine: RuntimeEngine) async throws -> RuntimeEngine {
        try await prepare(engine)
    }

    @MainActor
    public func endUsing(_ engine: RuntimeEngine) {}
}

// MARK: - Deriving source descriptions from engines

extension RuntimeSource {
    /// Whether this source is a built-in on-demand system cache whose
    /// lifecycle is managed through ``SourceCatalog/prepare(_:)``,
    /// ``SourceCatalog/beginUsing(_:)``, and ``SourceCatalog/endUsing(_:)``.
    var isOnDemandSystemCacheSource: Bool {
        switch self {
        case .driverKitCache, .kernelCache, .exclaveKitCache:
            return true
        case .local, .remote, .localSocket, .injectedTCP, .bonjour, .directTCP, .file, .frameworkInstance:
            return false
        }
    }
}

extension SourceKind {
    /// The kind `source` is listed as, or `nil` for a source the command-line
    /// tool does not serve: a file, which only the app opens and
    /// whose engine the catalog leaves out.
    public init?(source: RuntimeSource) {
        switch source {
        case .local:
            self = .local
        case .remote(_, let identifier, _):
            self = identifier == .macCatalyst ? .macCatalyst : .attachedXPC
        case .localSocket:
            self = .attachedSocket
        case .injectedTCP:
            self = .injectedDevice
        case .bonjour:
            self = .bonjour
        case .directTCP:
            self = .mirrored
        case .driverKitCache:
            self = .driverKit
        case .kernelCache:
            self = .kernel
        case .exclaveKitCache:
            self = .exclaveKit
        // A framework instance belongs to the app window that started it.
        case .file, .frameworkInstance:
            return nil
        }
    }
}

extension SourceSelector {
    /// The selector that reaches `engine` again: `local`, `catalyst`,
    /// `driverkit`, `kernel`, `exclavekit`, `pid:<n>` for an injected Mac
    /// process, `engine:<id>` for everything discovered over the network.
    public static func selector(for engine: RuntimeEngine) -> SourceSelector {
        switch SourceKind(source: engine.source) {
        case .local:
            return .local
        case .macCatalyst:
            return .macCatalyst
        case .driverKit:
            return .driverKit
        case .kernel:
            return .kernel
        case .exclaveKit:
            return .exclaveKit
        case .attachedXPC, .attachedSocket:
            if let processIdentifier = Int32(engine.source.identifier) {
                return .attachedProcess(processIdentifier: processIdentifier)
            }
            return .engine(identifier: engine.engineID)
        case .bonjour, .mirrored, .injectedDevice, nil:
            // By engine identifier, not by pid. The pid is the device's, and
            // `pid:<n>` means a process on this Mac — resolving one to the
            // other would attach to whatever happens to hold that pid here.
            return .engine(identifier: engine.engineID)
        }
    }
}

extension SourceInfo {
    /// `nil` for an engine on a source the command-line tool does not serve;
    /// see `SourceKind.init(source:)`.
    public init?(engine: RuntimeEngine) {
        guard let kind = SourceKind(source: engine.source) else { return nil }
        self.init(
            engineIdentifier: engine.engineID,
            displayName: engine.source.description,
            kind: kind,
            selector: .selector(for: engine),
            stableIdentity: engine.bookmarkScope.identityRawValue,
            isConnected: engine.state.isReady
        )
    }
}

extension SourcesResult {
    public init(snapshot: SourceCatalogSnapshot) {
        self.init(hosts: snapshot.sections.map { section in
            SourceHost(
                hostIdentifier: section.hostIdentifier,
                hostName: section.hostName,
                sources: section.engines.compactMap(SourceInfo.init(engine:))
            )
        })
    }
}

// MARK: - The manager as a catalog

#if os(macOS)
/// Reads a `RuntimeEngineManager` and remembers the last Catalyst helper
/// failure it reported, so a `--source catalyst` miss can say why.
@MainActor
public final class RuntimeEngineManagerCatalog: SourceCatalog {
    private let engineManager: RuntimeEngineManager
    private var catalystHelperFailure: String?
    private var eventSubscription: AnyCancellable?

    public init(engineManager: RuntimeEngineManager) {
        self.engineManager = engineManager
        eventSubscription = engineManager.eventPublisher.sink { [weak self] event in
            guard case .catalystHelperUnavailable(let error) = event else { return }
            self?.catalystHelperFailure = error.localizedDescription
        }
    }

    public func snapshot() -> SourceCatalogSnapshot {
        SourceCatalogSnapshot(
            systemEngines: engineManager.systemRuntimeEngines,
            attachedEngines: engineManager.attachedRuntimeEngines,
            bonjourEngines: engineManager.bonjourRuntimeEngines,
            mirroredEngines: engineManager.mirroredEngines.values.elements,
            // Files are the app's own: the command-line tool neither
            // lists nor reaches them (the file mode proposal's first
            // release leaves them out).
            sections: engineManager.runtimeEngineSections.compactMap { section in
                let engines = section.engines.filter { SourceKind(source: $0.source) != nil }
                guard !engines.isEmpty else { return nil }
                return SourceCatalogSection(hostIdentifier: section.hostID, hostName: section.hostName, engines: engines)
            },
            catalystHelperFailure: catalystHelperFailure
        )
    }

    public func terminate(_ engine: RuntimeEngine) {
        engineManager.terminateRuntimeEngine(for: engine.source)
    }

    public func prepare(_ engine: RuntimeEngine) async throws -> RuntimeEngine {
        guard engine.source.isOnDemandSystemCacheSource else { return engine }
        guard let preparedEngine = try await engineManager.prepareOnDemandCacheEngine(for: engine.source) else {
            throw CommandFailure(
                code: .sourceUnavailable,
                message: Self.unavailableMessage(for: engine.source)
            )
        }
        return preparedEngine
    }

    public func beginUsing(_ engine: RuntimeEngine) async throws -> RuntimeEngine {
        guard engine.source.isOnDemandSystemCacheSource else { return engine }
        guard let preparedEngine = try await engineManager.beginOnDemandCacheDemand(for: engine.source) else {
            throw CommandFailure(
                code: .sourceUnavailable,
                message: Self.unavailableMessage(for: engine.source)
            )
        }
        return preparedEngine
    }

    public func endUsing(_ engine: RuntimeEngine) {
        guard engine.source.isOnDemandSystemCacheSource else { return }
        engineManager.endOnDemandCacheDemand(for: engine)
    }

    private static func unavailableMessage(for source: RuntimeSource) -> String {
        switch source {
        case .driverKitCache:
            return "This Mac's DriverKit dyld shared cache is not available."
        case .kernelCache:
            return "This Mac's kernelcache is not available."
        case .exclaveKitCache:
            return "This Mac's ExclaveKit dyld shared cache is not available."
        case .local, .remote, .localSocket, .injectedTCP, .bonjour, .directTCP, .file, .frameworkInstance:
            return "Source '\(source.description)' is not available."
        }
    }
}
#endif
