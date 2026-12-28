import Foundation
import Observation
import FoundationToolbox
import Dependencies
import DependenciesMacros
import SwiftNavigation
import RuntimeViewerSettings
import RuntimeViewerAppCore
import SwiftMCP

/// Holds `MCPService.serverState` so that reading it can be tracked: the status popover follows
/// it through `Observable.tracking`, the way views follow the settings, and any number of
/// popovers can follow it at once.
@Observable
@MainActor
private final class MCPServerStateStorage {
    var state: MCPServerState = .stopped
}

@Loggable
@MainActor
public final class MCPService {
    fileprivate static let shared = MCPService()

    @Dependency(\.settings)
    private var settings

    private let serverStateStorage = MCPServerStateStorage()

    /// Where the server stands. Assigning the value it already has notifies no one.
    public private(set) var serverState: MCPServerState {
        get { serverStateStorage.state }
        set {
            guard newValue != serverStateStorage.state else { return }
            serverStateStorage.state = newValue
        }
    }

    private(set) var transport: HTTPSSETransport?

    private var startTask: Task<Void, Never>?

    private var observeToken: ObserveToken?

    private var previousMCPEnabled: Bool?

    private var previousMCPUsesFixedPort: Bool?

    private var previousMCPFixedPort: UInt16?

    private var documentProvider: MCPBridgeDocumentProvider?

    private var restartTask: Task<Void, Never>?

    private let portFilePath: String

    /// True while this instance owns the on-disk port file. A failed-bind
    /// instance never wrote one, so its `stop()` must not delete the file
    /// the winning instance's clients rely on (proposal 0006).
    private var hasWrittenPortFile = false

    private convenience init() {
        let portFileURL = Settings.MCP.portFileURL
        do {
            try FileManager.default.createDirectory(at: portFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            #log(.error,"Failed to create app support directory: \(error)")
        }
        self.init(portFilePath: portFileURL.path)
    }

    /// Internal seam so tests can point the port file at a scratch location.
    init(portFilePath: String) {
        self.portFilePath = portFilePath
    }

    isolated deinit {
        stop()
    }

    public func start(for documentProvider: some MCPBridgeDocumentProvider) {
        self.documentProvider = documentProvider

        // Initialize previous values before observing to avoid a spurious restart
        let currentMCP = settings.mcp
        previousMCPEnabled = currentMCP.isEnabled
        previousMCPUsesFixedPort = currentMCP.useFixedPort
        previousMCPFixedPort = currentMCP.fixedPort

        guard currentMCP.isEnabled else {
            serverState = .disabled
            observe()
            return
        }
        startTask = Task {
            let mcpSettings = settings.mcp
            let port: UInt16 = mcpSettings.useFixedPort ? mcpSettings.fixedPort : 0
            await startTransport(on: port, for: documentProvider)
            observe()
        }
    }

    /// Binds the MCP transport on `port` (`0` = ephemeral). Split from
    /// `start(for:)` so tests can drive the bind path without going through
    /// settings.
    ///
    /// `transport.start()` returns only after the listener is bound, so
    /// reaching the success path IS the bind confirmation — no fixed sleep,
    /// and the port file is written only for a listener that actually
    /// exists. On failure the transport is torn down: its NIO event-loop
    /// group is created eagerly at init, so a lost bind race (e.g. the
    /// fixed port is held by another RuntimeViewer instance) must not keep
    /// `System.coreCount` event loops and their threads resident, and the
    /// state must report `.stopped` truthfully (proposal 0006).
    func startTransport(on port: UInt16, for documentProvider: some MCPBridgeDocumentProvider) async {
        let mcpServer = MCPBridgeServer(documentProvider: documentProvider)
        let boundTransport = HTTPSSETransport(server: mcpServer, host: "127.0.0.1", port: Int(port))
        // No web page may use the server. The loopback address keeps other machines out, not the
        // pages open in this one's browser, which name themselves in `Origin`; the transport
        // otherwise serves them all and lets them read the answers. A native client sends no
        // `Origin` and is let through.
        boundTransport.allowedOrigins = []
        // Assigned before the first suspension point: a start task cancelled
        // while it waits must not overwrite the transport of the task that
        // replaced it. The tools are registered before the listener exists.
        transport = boundTransport
        await mcpServer.registerCrossReferenceToolsIfAvailable()
        do {
            try await boundTransport.start()
            guard !Task.isCancelled else {
                // stop() ran while the bind was in flight and already set the
                // user-facing state; just release this instance's resources.
                if transport === boundTransport { transport = nil }
                try? await boundTransport.stop()
                return
            }
            let boundPort = UInt16(boundTransport.port)
            writePortFile(port: boundPort)
            #log(.info,"MCP HTTP+SSE server listening on port \(boundPort)")
            serverState = .running(port: boundPort)
        } catch {
            #log(.error,"Failed to start MCP server: \(error)")
            if transport === boundTransport { transport = nil }
            try? await boundTransport.stop()
            if !Task.isCancelled {
                serverState = .stopped
            }
        }
    }

    /// Starts the server again for the document provider of the last `start(for:)`. The app
    /// starts the server at launch, so a provider is there whenever the status popover can ask.
    public func resume() {
        guard let documentProvider else {
            #log(.error, "Cannot resume the MCP server: it was never started with a document provider")
            return
        }
        start(for: documentProvider)
    }

    public func stop() {
        startTask?.cancel()
        startTask = nil
        restartTask?.cancel()
        restartTask = nil
        if let transport {
            Task.detached {
                try? await transport.stop()
            }
        }
        transport = nil
        let isEnabled = settings.mcp.isEnabled
        serverState = isEnabled ? .stopped : .disabled
        removePortFileIfOwned()
        observeToken?.cancel()
        observeToken = nil
    }

    private func observe() {
        observeToken = SwiftNavigation.observe { [weak self] in
            guard let self else { return }
            let mcpSettings = settings.mcp
            let isMCPEnabled = mcpSettings.isEnabled
            let isUsesFixedPort = mcpSettings.useFixedPort
            let fixedPort = mcpSettings.fixedPort

            let enabledChanged = isMCPEnabled != previousMCPEnabled
            let portChanged = isUsesFixedPort != previousMCPUsesFixedPort || fixedPort != previousMCPFixedPort

            previousMCPEnabled = isMCPEnabled
            previousMCPUsesFixedPort = isUsesFixedPort
            previousMCPFixedPort = fixedPort

            if enabledChanged || portChanged {
                if !isMCPEnabled {
                    serverState = .disabled
                }
                scheduleRestart(enabled: isMCPEnabled)
            }
        }
    }

    private func scheduleRestart(enabled: Bool) {
        restartTask?.cancel()
        restartTask = Task {
            // Debounce: wait for settings to stabilize (e.g. user typing port number)
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if enabled {
                stop()
                if let documentProvider {
                    start(for: documentProvider)
                }
            } else {
                stop()
                observe()
            }
        }
    }

    // MARK: - Port File

    private func writePortFile(port: UInt16) {
        do {
            try "\(port)".write(toFile: portFilePath, atomically: true, encoding: .utf8)
            hasWrittenPortFile = true
            #log(.info,"Wrote MCP HTTP+SSE port \(port) to \(self.portFilePath)")
        } catch {
            #log(.error,"Failed to write port file: \(error)")
        }
    }

    private func removePortFileIfOwned() {
        guard hasWrittenPortFile else { return }
        hasWrittenPortFile = false
        do {
            try FileManager.default.removeItem(atPath: portFilePath)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            // File already removed, ignore
        } catch {
            #log(.error,"Failed to remove port file: \(error)")
        }
    }
}

// MARK: - Dependencies

extension DependencyValues {
    @DependencyEntry(liveValue: MainActor.assumeIsolated { MCPService.shared })
    public var mcpService: MCPService
}

extension MCPServerClient {
    /// The client that drives the service `service` returns, looked up at every call.
    static func driving(_ service: @escaping @MainActor @Sendable () -> MCPService) -> MCPServerClient {
        MCPServerClient(
            state: { service().serverState },
            start: { service().resume() },
            stop: { service().stop() }
        )
    }
}

/// The live value of the client RuntimeViewerAppCore declares for the status popover: the app's
/// one `MCPService`.
extension MCPServerClientKey: @retroactive DependencyKey {
    public static let liveValue = MCPServerClient.driving { MCPService.shared }
}
