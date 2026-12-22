import Testing
import Foundation
import RuntimeViewerCore
import RuntimeViewerCommunication
@testable import RuntimeViewerCrossReferences

/// A file's images are never mapped into a process, so there is no
/// code to scan: an engine reading a file answers every cross-reference
/// command the way a peer without the commands does, which the app already
/// shows as a source that cannot serve cross references.
///
/// Only in a build with the analysis: one without it answers every engine
/// that it does not include them (`RuntimeCrossReferencesAvailabilityTests`).
@Suite("Cross references on an engine reading a file", .enabled(if: RuntimeCrossReferences.isAvailable, "a build without the analysis throws unavailableInThisBuild first"))
struct FileEngineCrossReferencesTests {
    @Test("An engine reading a file answers cross-reference commands as a peer without them, without asking")
    func fileEnginesStillAnswerUnknownCommandInOfficialBuilds() async throws {
        let file = try RuntimeFile(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        let engine = try RuntimeEngine(reading: file, engineID: "file-cross-references-test")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        do {
            _ = try await engine.preparedCrossReferenceByteCount()
            Issue.record("an engine reading a file answered a cross-reference command")
        } catch let error as RuntimeNetworkRequestError {
            #expect(error.isUnknownCommand, "the engine answered \(error.message)")
        }
    }

    @Test("The DriverKit shared cache engine answers cross-reference commands as unsupported without asking")
    func driverKitCacheEngineAnswersUnknownCommand() async throws {
        let engine = RuntimeEngine(source: .driverKitCache, engineID: "driverkit-cross-references-test")
        #expect(await engine.forwardsRequests)
        #expect(engine.preparesImagesForSearch)

        do {
            _ = try await engine.preparedCrossReferenceByteCount()
            Issue.record("the DriverKit shared cache engine answered a cross-reference command")
        } catch let error as RuntimeNetworkRequestError {
            #expect(error.isUnknownCommand, "the engine answered \(error.message)")
        }
    }

    @Test("The kernelcache engine answers cross-reference commands as unsupported without asking")
    func kernelCacheEngineAnswersUnknownCommand() async throws {
        let engine = RuntimeEngine(source: .kernelCache, engineID: "kernelcache-cross-references-test")
        #expect(await engine.forwardsRequests)
        #expect(!engine.preparesImagesForSearch)

        do {
            _ = try await engine.preparedCrossReferenceByteCount()
            Issue.record("the kernelcache engine answered a cross-reference command")
        } catch let error as RuntimeNetworkRequestError {
            #expect(error.isUnknownCommand, "the engine answered \(error.message)")
        }
    }

    @Test("The ExclaveKit shared cache engine answers cross-reference commands as unsupported without asking")
    func exclaveKitCacheEngineAnswersUnknownCommand() async throws {
        let engine = RuntimeEngine(source: .exclaveKitCache, engineID: "exclavekit-cross-references-test")
        #expect(await engine.forwardsRequests)
        #expect(engine.preparesImagesForSearch)

        do {
            _ = try await engine.preparedCrossReferenceByteCount()
            Issue.record("the ExclaveKit shared cache engine answered a cross-reference command")
        } catch let error as RuntimeNetworkRequestError {
            #expect(error.isUnknownCommand, "the engine answered \(error.message)")
        }
    }
}
