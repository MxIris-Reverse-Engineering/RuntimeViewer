import Foundation
import FoundationToolbox
import ObjCIndexing

/// The `ObjCResolutionSession` the Objective-C prints of one image share while
/// they keep coming, let go once they stop.
///
/// The index keeps no member of any class, protocol or category: each print
/// parses its object, its superclasses and the protocols it adopts. A corpus
/// build shares one session among its prints for as long as it runs, but an
/// interface export, the content pane, MCP and the command-line tool ask for
/// one object at a time — an export sends one `InterfaceCommand` per object
/// from the process that asked — and the serving process has nowhere to hang a
/// session spanning those requests. Without one, every class parses its whole
/// superclass chain again, `NSObject` and `NSView` for every view.
///
/// So each image's section keeps one of these. A print takes the current
/// session, making one when there is none, and gives it back when it is done;
/// once the last print has given it back and `idleDuration` has passed without
/// another, the session is released, and with it everything it parsed. A
/// print that arrives while the session is idle takes it again and puts the
/// release off. Nothing else is kept: between bursts of printing the image
/// holds no parsed member, which is what the on-demand parsing exists for.
///
/// Prints that follow each other within `idleDuration` read superclasses and
/// protocols as the first of them parsed them. In image mode a class is read
/// as it is in memory, and the Swift runtime rewrites a class whose layout it
/// settles at run time when it first initializes it, so a superclass the
/// runtime initialized in between is seen as it was before — the same
/// first-reading-wins rule a corpus build's session follows for the rest of
/// its build (`ObjCResolutionSession`). A class's own information is never
/// kept by a session, so each print reads its own object as it is now.
///
/// The corpus build never comes here: it keeps a session of its own for the
/// whole build (`RuntimeEngine.InterfaceCorpusPrinting`).
///
/// The release is scheduled on a dispatch queue rather than with a task's
/// sleep: it needs nothing of Swift concurrency, and nothing here may wait.
final class RuntimeObjCIdleResolutionSession: Sendable {
    /// Schedules `release` to run after `delay` seconds.
    typealias ReleaseScheduler = @Sendable (_ delay: TimeInterval, _ release: @escaping @Sendable () -> Void) -> Void

    /// How long a session outlives the last print that used it, unless
    /// another print takes it first: long enough to span the gaps between the
    /// requests of an export, short enough that a burst of printing leaves
    /// nothing behind.
    static let defaultIdleDuration: TimeInterval = 2

    /// Runs `release` on a global queue after `delay`.
    static let dispatchReleaseScheduler: ReleaseScheduler = { delay, release in
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: release)
    }

    private struct State: Sendable {
        var session: ObjCResolutionSession?

        /// Prints holding the session now.
        var activePrintCount = 0

        /// Changes whenever a print starts and whenever the last print
        /// finishes; a scheduled release whose generation is no longer the
        /// current one was overtaken by a print and does nothing.
        var releaseGeneration = 0

        var madeSessionCount = 0
    }

    let idleDuration: TimeInterval

    private let releaseScheduler: ReleaseScheduler

    private let state = Mutex(State())

    /// `releaseScheduler` is what a test replaces to decide itself when the
    /// idle time is over.
    init(idleDuration: TimeInterval = defaultIdleDuration, releaseScheduler: @escaping ReleaseScheduler = dispatchReleaseScheduler) {
        self.idleDuration = idleDuration
        self.releaseScheduler = releaseScheduler
    }

    /// Runs `body` with the current session, which it shares with every print
    /// that overlaps it or follows it within `idleDuration`.
    func withSession<BodyResult>(_ body: (ObjCResolutionSession) throws -> BodyResult) rethrows -> BodyResult {
        let session = takeSession()
        defer { giveSessionBack() }
        return try body(session)
    }

    /// The session prints share now, `nil` when none is held.
    var currentSession: ObjCResolutionSession? {
        state.withLock { $0.session }
    }

    /// How many sessions this holder has made, which tells a test whether a
    /// print came through it at all.
    var madeSessionCount: Int {
        state.withLock { $0.madeSessionCount }
    }

    private func takeSession() -> ObjCResolutionSession {
        state.withLock { state in
            state.activePrintCount += 1
            state.releaseGeneration &+= 1
            if let session = state.session {
                return session
            }
            let session = ObjCResolutionSession()
            state.session = session
            state.madeSessionCount += 1
            return session
        }
    }

    private func giveSessionBack() {
        let releaseGeneration: Int? = state.withLock { state in
            state.activePrintCount -= 1
            guard state.activePrintCount == 0 else { return nil }
            state.releaseGeneration &+= 1
            return state.releaseGeneration
        }
        guard let releaseGeneration else { return }
        releaseScheduler(idleDuration) { [weak self] in
            guard let self else { return }
            releaseSession(scheduledAt: releaseGeneration)
        }
    }

    private func releaseSession(scheduledAt releaseGeneration: Int) {
        // Taken out under the lock, freed outside it: freeing a session frees
        // everything it parsed.
        let releasedSession: ObjCResolutionSession? = state.withLock { state in
            guard state.activePrintCount == 0, state.releaseGeneration == releaseGeneration else { return nil }
            defer { state.session = nil }
            return state.session
        }
        withExtendedLifetime(releasedSession) {}
    }
}
