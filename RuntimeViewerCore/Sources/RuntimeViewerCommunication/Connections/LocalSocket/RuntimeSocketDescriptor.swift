import Foundation
import FoundationToolbox

/// A socket descriptor that several threads use at once — one blocked in
/// `recv` or `accept`, another sending — and that any of them may invalidate.
///
/// Closing the descriptor while another thread can still be about to use its
/// number is the hazard this type exists for. Once closed, the system hands
/// the number to the next `open`, `socket` or `pipe` in the process, and a late
/// `recv` then reads that file's data, a late `send` writes into it and a late
/// `close` closes it. So invalidating only shuts the socket down — which wakes
/// every call blocked on a connected socket — or, for a listening one, makes a
/// connection to it, as Darwin's `shutdown(2)` wakes no `accept` — and the
/// descriptor is closed when the last call in flight has returned, exactly
/// once. No call starts once it is invalidated.
///
/// `@unchecked Sendable`: the descriptor and the system calls never change, and
/// the rest is behind a `Mutex`.
final class RuntimeSocketDescriptor: @unchecked Sendable {
    private struct State {
        var isInvalidated = false
        var callsInFlight = 0
    }

    private let socketDescriptor: Int32
    private let systemCalls: any RuntimeSocketSystemCalls
    private let isListening: Bool
    private let state = Mutex(State())

    /// Takes ownership of `socketDescriptor`: it is closed through
    /// `systemCalls` once invalidated and no longer in use.
    ///
    /// - Parameter isListening: Whether `socketDescriptor` listens, so that
    ///   invalidating it wakes the `accept` blocked on it the way that works
    ///   for a listening socket. The socket cannot be asked: Darwin does not
    ///   answer `SO_ACCEPTCONN`.
    init(_ socketDescriptor: Int32, systemCalls: any RuntimeSocketSystemCalls, isListening: Bool = false) {
        self.socketDescriptor = socketDescriptor
        self.systemCalls = systemCalls
        self.isListening = isListening
    }

    /// Whether ``invalidate()`` has been called.
    var isInvalidated: Bool {
        state.withLock { $0.isInvalidated }
    }

    /// Runs `body` with the descriptor, which stays open until `body` returns;
    /// `nil` without running it once the descriptor is invalidated.
    ///
    /// `body` may block — in `recv`, `send` or `accept` — and is woken by
    /// ``invalidate()``.
    func withDescriptor<Result>(_ body: (Int32) throws -> Result) rethrows -> Result? {
        let mayUse = state.withLock { current in
            guard !current.isInvalidated else { return false }
            current.callsInFlight += 1
            return true
        }
        guard mayUse else { return nil }
        defer { endCall() }
        return try body(socketDescriptor)
    }

    /// Wakes every call blocked on the socket and closes it as soon as no call
    /// is using it.
    ///
    /// - Returns: `true` for the call that invalidated it, `false` for every
    ///   later one.
    @discardableResult
    func invalidate() -> Bool {
        // The shutdown counts as a call in flight, so that a call ending at the
        // same time cannot close the descriptor before it is shut down.
        let isFirst = state.withLock { current in
            guard !current.isInvalidated else { return false }
            current.isInvalidated = true
            current.callsInFlight += 1
            return true
        }
        guard isFirst else { return false }
        systemCalls.shutdown(socketDescriptor)
        if isListening {
            systemCalls.wakeAccept(onListeningSocket: socketDescriptor)
        }
        endCall()
        return true
    }

    private func endCall() {
        let closes = state.withLock { current in
            current.callsInFlight -= 1
            return current.isInvalidated && current.callsInFlight == 0
        }
        if closes {
            systemCalls.close(socketDescriptor)
        }
    }
}
