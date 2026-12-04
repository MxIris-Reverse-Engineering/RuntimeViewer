import Testing
import Foundation
@testable import RuntimeViewerCommunication

/// The local socket server's accept loop used to end at the first `accept`
/// that failed, leaving a server that listened on and never took a client
/// again: an injected process whose connection dropped could not dial back.
/// `accept` fails without the server being stopped when a signal interrupts it
/// (`EINTR`), when a client gives up before it is accepted (`ECONNABORTED`) and
/// when the process is out of descriptors (`EMFILE`). The codebase audit's CA.18.
@Suite("Local socket accept retry", .serialized)
struct RuntimeLocalSocketAcceptRetryTests {
    @Test("The server keeps accepting after an accept fails", arguments: [
        [ECONNABORTED],
        [EINTR],
        [EMFILE, ECONNABORTED],
    ])
    func serverKeepsAcceptingAfterFailedAccept(errorNumbers: [Int32]) async throws {
        let identifier = "test-accept-retry-\(UUID().uuidString)"
        let systemCalls = ScriptedSocketSystemCalls()
        systemCalls.failNextAccepts(with: errorNumbers)
        let server = RuntimeLocalSocketServerConnection(identifier: identifier, systemCalls: systemCalls)
        try await server.start()
        defer { server.stop() }

        let client = try await RuntimeLocalSocketClientConnection(identifier: identifier, timeout: 5)
        defer { client.stop() }

        #expect(await Self.waitUntilConnected(server, timeout: 5), "The server never accepted the client after accept failed with \(errorNumbers).")
    }

    /// Stopping the server wakes the `accept` blocked in it — with a connection
    /// of its own, as Darwin's `shutdown(2)` wakes none on a listening socket.
    /// The loop must take that for the stop, not for a client or a failure to
    /// retry, and end instead of spinning.
    @Test("Stopping the server ends the accept loop")
    func stoppingServerEndsAcceptLoop() async throws {
        let identifier = "test-accept-stop-\(UUID().uuidString)"
        let systemCalls = ScriptedSocketSystemCalls()
        let server = RuntimeLocalSocketServerConnection(identifier: identifier, systemCalls: systemCalls)
        try await server.start()
        try await Task.sleep(nanoseconds: 100_000_000)

        server.stop()
        try await Task.sleep(nanoseconds: 300_000_000)
        let acceptCallsAfterStopping = systemCalls.acceptCalls
        try await Task.sleep(nanoseconds: 500_000_000)

        #expect(systemCalls.acceptCalls == acceptCallsAfterStopping, "The accept loop kept calling accept after the server stopped.")
    }

    /// Stopping a server whose loop waits in `accept` frees its port, so the same target can be
    /// injected into again (CA.37 of the 2026-12-04 codebase audit). Darwin's `shutdown(2)` leaves a
    /// listening socket alone — `soshutdown` answers `ENOTCONN` for a socket that is not connected —
    /// and wakes no `accept` blocked on it; a stop that only shut the socket down left the loop
    /// blocked, the socket open and the port taken, and a server for the same identifier failed to
    /// bind with `EADDRINUSE`. The system's own calls: the scripted ones cannot show what the kernel
    /// does.
    @Test("Stopping the server frees its port for a server of the same identifier")
    func stoppingServerFreesItsPort() async throws {
        let identifier = "test-accept-stop-port-\(UUID().uuidString)"
        let server = RuntimeLocalSocketServerConnection(identifier: identifier)
        try await server.start()
        // Long enough for the loop to be blocked in `accept`.
        try await Task.sleep(nanoseconds: 100_000_000)

        server.stop()

        let restartedServer = RuntimeLocalSocketServerConnection(identifier: identifier)
        defer { restartedServer.stop() }
        var lastError: (any Error)?
        let deadline = Date().addingTimeInterval(2)
        repeat {
            do {
                try await restartedServer.start()
                lastError = nil
                break
            } catch {
                lastError = error
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        } while Date() < deadline
        #expect(lastError == nil, "A server for the same identifier could not listen two seconds after the first stopped: \(String(describing: lastError))")
    }

    private static func waitUntilConnected(_ server: RuntimeLocalSocketServerConnection, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if server.state == .connected { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return server.state == .connected
    }
}
