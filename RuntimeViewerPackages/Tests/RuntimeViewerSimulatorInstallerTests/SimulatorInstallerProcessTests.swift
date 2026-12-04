#if os(macOS)

import Foundation
import Testing
@testable import RuntimeViewerSimulatorInstaller

/// How the installer runs `xcrun simctl` and `ditto` (CA.40 of the 2026-12-04 codebase audit):
/// `simctl list devices available -j` prints about 400 bytes a device, past a pipe's 64 KB
/// buffer on a Mac with a few runtimes installed, and a child that cannot write blocks before
/// it exits.
@Suite("Simulator installer processes")
struct SimulatorInstallerProcessTests {
    /// What a child that may block forever gets before the test gives up on it.
    private static let deadline: Duration = .seconds(20)

    private enum Outcome: Sendable {
        case succeeded(output: String)
        case commandFailed(errorOutput: String)
        case failedOtherwise(description: String)
        case timedOut
    }

    /// Resumes its continuation once: with the command's outcome, or with `.timedOut` at the
    /// deadline. A command that blocks forever is left behind instead of awaited, so the test
    /// fails instead of hanging the run.
    private final class SingleResumption: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Outcome, Never>?

        init(_ continuation: CheckedContinuation<Outcome, Never>) {
            self.continuation = continuation
        }

        func resume(returning outcome: Outcome) {
            lock.lock()
            let pendingContinuation = continuation
            continuation = nil
            lock.unlock()
            pendingContinuation?.resume(returning: outcome)
        }
    }

    private static func run(_ script: String) async -> Outcome {
        await withCheckedContinuation { continuation in
            let resumption = SingleResumption(continuation)
            Task {
                do {
                    let output = try await SimulatorRuntimeViewerInstallerService.runProcess(executable: "/bin/sh", arguments: ["-c", script])
                    resumption.resume(returning: .succeeded(output: output))
                } catch SimulatorRuntimeViewerInstallerError.commandFailed(_, _, _, let errorOutput) {
                    resumption.resume(returning: .commandFailed(errorOutput: errorOutput))
                } catch {
                    resumption.resume(returning: .failedOtherwise(description: "\(error)"))
                }
            }
            Task {
                try? await Task.sleep(for: deadline)
                resumption.resume(returning: .timedOut)
            }
        }
    }

    @Test("a command that prints more than a pipe holds finishes, with all of its output")
    func outputLargerThanAPipeBuffer() async {
        // 256 KB on standard output, four times a pipe's buffer.
        let outcome = await Self.run("head -c 262144 /dev/zero | tr '\\0' 'a'")

        guard case .succeeded(let output) = outcome else {
            Issue.record("expected the command's output, got \(outcome) — a command that never finishes means the installer waited for it to exit before reading what it printed")
            return
        }
        #expect(output.utf8.count == 262_144)
        #expect(output.allSatisfy { $0 == "a" })
    }

    @Test("a failing command that prints more than a pipe holds on standard error reports what it printed")
    func errorOutputLargerThanAPipeBuffer() async {
        let outcome = await Self.run("head -c 262144 /dev/zero | tr '\\0' 'e' 1>&2; exit 3")

        guard case .commandFailed(let errorOutput) = outcome else {
            Issue.record("expected the command to fail with what it printed, got \(outcome) — a command that never finishes means the installer waited for it to exit before reading what it printed")
            return
        }
        #expect(errorOutput.utf8.count == 262_144)
    }
}

#endif
