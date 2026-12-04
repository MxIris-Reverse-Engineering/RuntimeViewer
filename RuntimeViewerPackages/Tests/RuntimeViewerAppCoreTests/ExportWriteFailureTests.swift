#if os(macOS)

import Foundation
import RuntimeViewerArchitectures
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// An export whose files cannot be written says so (CA.43 of the 2026-12-04 codebase audit).
/// Core reports a failed writing phase and then the export's result; both export sheets used
/// to take the result alone and report every interface written — with nothing on disk.
@Suite("Export write failures", .serialized)
@MainActor
struct ExportWriteFailureTests {
    /// The errors a view model shows, in order.
    private final class ErrorRecorder {
        var errors: [any Error] = []
    }

    /// A directory of the test's own under the temporary directory.
    private static func makeDirectory(_ label: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportWriteFailureTests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func makeReadOnly(_ directory: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    }

    /// Makes `directory` and everything in it writable again, then removes it.
    private static func remove(_ directory: URL) {
        if let enumerator = FileManager.default.enumerator(atPath: directory.path) {
            for case let relativePath as String in enumerator {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent(relativePath).path)
            }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("a batch export that cannot write an image's files reports that image as failed")
    func batchExportReportsTheImageFailed() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "ExportWriteFailureTests.batch", loading: [TestImages.libobjc])
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.indexing.isEnabled = false

        let destination = try Self.makeDirectory("batch")
        defer { Self.remove(destination) }
        // The image's directory is there already, and nothing can be written into it.
        let imageDirectory = destination.appendingPathComponent("libobjc.A.dylib", isDirectory: true)
        try FileManager.default.createDirectory(at: imageDirectory, withIntermediateDirectories: true)
        try Self.makeReadOnly(imageDirectory)

        let image = BatchExportingImage(path: TestImages.libobjc, name: "libobjc.A.dylib")
        let exportingState = BatchExportingState()
        exportingState.availableImages = [image]
        exportingState.selectedImagePaths = [image.path]
        exportingState.destinationURL = destination
        exportingState.includeMetadata = false

        let router = MockRouter<ExportingRoute>()
        let viewModel = environment.make {
            BatchExportingProgressViewModel(exportingState: exportingState, documentState: environment.documentState, router: router)
        }
        defer { withExtendedLifetime(viewModel) {} }
        let startExport = PublishRelay<Void>()
        _ = viewModel.transform(.init(startExport: startExport.asSignal()))

        startExport.accept(())
        try await waitUntil(timeout: 120) { exportingState.aggregatedResult != nil }

        let outcome = try #require(exportingState.perImageOutcomes.first)
        #expect(!outcome.didSucceed, "nothing of the image was written, yet it was reported as exported")
        #expect(exportingState.aggregatedResult?.imagesFailed == 1)
        #expect(exportingState.aggregatedResult?.interfacesSucceeded == 0)
    }

    @Test("an export that cannot write its files shows the error instead of reporting them written")
    func singleExportShowsTheError() async throws {
        let engine = try await TestRuntimeEngine.makeConnected(engineID: "ExportWriteFailureTests.single", loading: [TestImages.libobjc])
        let environment = ViewModelTestEnvironment(runtimeEngine: engine)
        environment.settings.indexing.isEnabled = false

        let destination = try Self.makeDirectory("single")
        defer { Self.remove(destination) }
        try Self.makeReadOnly(destination)

        let exportingState = ExportingState(imagePath: TestImages.libobjc, imageName: "libobjc.A.dylib")
        exportingState.destinationURL = destination
        exportingState.includeMetadata = false

        let router = MockRouter<ExportingRoute>()
        let viewModel = environment.make {
            ExportingProgressViewModel(exportingState: exportingState, documentState: environment.documentState, router: router)
        }
        defer { withExtendedLifetime(viewModel) {} }
        let errorRecorder = ErrorRecorder()
        let errorSubscription = viewModel.errorRelay.subscribeOnNext { error in
            errorRecorder.errors.append(error)
        }
        defer { errorSubscription.dispose() }
        _ = viewModel.transform(.init(startExport: .empty()))
        let movedOnToCompletion = {
            router.triggeredRoutes.contains { route in
                if case .next = route { return true }
                return false
            }
        }

        viewModel.startExport()
        try await waitUntil(timeout: 120) { !errorRecorder.errors.isEmpty || movedOnToCompletion() }

        #expect(!errorRecorder.errors.isEmpty, "the export wrote nothing, and no error was shown")
        #expect(!movedOnToCompletion(), "the sheet moved on to its completion page as if the interfaces were written")
    }
}

#endif
