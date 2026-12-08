import Foundation
import Combine
import RuntimeViewerCommunication

/// A connection that records the wire names handlers were installed under and
/// does nothing else; these tests assemble a command table, they never use
/// one.
final class RecordingConnection: RuntimeConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedNames: [String] = []

    var installedNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedNames
    }

    private func record(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        recordedNames.append(name)
    }

    private struct NotSendHere: Error {}

    let statePublisher = Empty<RuntimeConnectionState, Never>(completeImmediately: false)

    var state: RuntimeConnectionState { .connected }

    func stop() {}

    func sendMessage(name: String) async throws {
        throw NotSendHere()
    }

    func sendMessage<Request: Codable>(name: String, request: Request) async throws {
        throw NotSendHere()
    }

    func sendMessage<Response: Codable>(name: String) async throws -> Response {
        throw NotSendHere()
    }

    func sendMessage<Request: RuntimeRequest>(request: Request) async throws -> Request.Response {
        throw NotSendHere()
    }

    func sendMessage<Response: Codable>(name: String, request: some Codable) async throws -> Response {
        throw NotSendHere()
    }

    func setMessageHandler(name: String, handler: @escaping @Sendable () async throws -> Void) {
        record(name)
    }

    func setMessageHandler<Request: Codable>(name: String, handler: @escaping @Sendable (Request) async throws -> Void) {
        record(name)
    }

    func setMessageHandler<Response: Codable>(name: String, handler: @escaping @Sendable () async throws -> Response) {
        record(name)
    }

    func setMessageHandler<Request: RuntimeRequest>(requestType: Request.Type, handler: @escaping @Sendable (Request) async throws -> Request.Response) {
        record(Request.identifier)
    }

    func setMessageHandler<Request: Codable, Response: Codable>(name: String, handler: @escaping @Sendable (Request) async throws -> Response) {
        record(name)
    }
}
