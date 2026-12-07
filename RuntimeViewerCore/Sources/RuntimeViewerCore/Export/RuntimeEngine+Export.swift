import MachOKit
import FoundationToolbox
import RuntimeViewerObjC
import Foundation
import Combine
import RuntimeViewerCommunication
import Demangling
import OrderedCollections

extension RuntimeEngine {
    public enum RuntimeExportError: Error {
        case interfaceGenerationFailed(RuntimeObject)
    }

    public func exportInterfaces(
        with configuration: RuntimeInterfaceExportConfiguration,
        reporter: RuntimeInterfaceExportReporter,
    ) async throws {
        defer { reporter.finish() }
        let startTime = CFAbsoluteTimeGetCurrent()

        reporter.send(.phaseStarted(.preparing))
        // A C++ interface names the classes and namespaces declared in it
        // without printing them, so each of them is exported on its own.
        let allObjects = try await objects(
            in: configuration.imagePath,
            includesCPlusPlusObjects: configuration.includesCPlusPlusObjects
        ).exportedObjects
        reporter.send(.phaseCompleted(.preparing))

        reporter.send(.phaseStarted(.exporting))
        var results: [RuntimeInterfaceExportItem] = []
        var failed = 0
        let total = allObjects.count
        // An export keeps its text: it waits for the serving process's type
        // index rather than writing the `__C.` names it would print while the
        // index is still being built (proposal swift-type-indexing-package).
        var exportGenerationOptions = configuration.generationOptions
        exportGenerationOptions.waitsForTypeIndex = true

        for (index, object) in allObjects.enumerated() {
            try Task.checkCancellation()
            reporter.send(.objectStarted(object, current: index + 1, total: total))
            do {
                guard let runtimeInterface = try await interface(for: object, options: exportGenerationOptions) else {
                    throw RuntimeExportError.interfaceGenerationFailed(object)
                }
                // Printed as empty: everything in it is left out by Print
                // Exported Declarations Only. Exported as nothing rather than
                // as an empty file, and counted neither way.
                guard !runtimeInterface.interfaceString.isEmpty else {
                    reporter.send(.objectCompleted(object, runtimeInterface.interfaceString))
                    continue
                }
                let item = RuntimeInterfaceExportItem(
                    object: object,
                    plainText: runtimeInterface.interfaceString.string,
                    suggestedFileName: object.exportFileName,
                )
                results.append(item)
                reporter.send(.objectCompleted(object, runtimeInterface.interfaceString))
            } catch {
                failed += 1
                reporter.send(.objectFailed(object, error))
            }
        }
        reporter.send(.phaseCompleted(.exporting))

        reporter.send(.phaseStarted(.writing))

        // An interface counts as succeeded once its file is written, not once it is printed
        // (CA.43 of the 2026-12-04 codebase audit): a group whose writing fails — the
        // destination read-only, the disk full — counts every interface of it as failed, the
        // other groups are still written, and the phase reports the first failure.
        var writtenCountsByGroup: [RuntimeInterfaceExportItem.Group: Int] = [:]
        var writeFailed = 0
        var writingFailure: (any Swift.Error)?

        for group in RuntimeInterfaceExportItem.Group.allCases {
            let items = results.filter { $0.group == group }
            guard !items.isEmpty else { continue }
            do {
                let writeResult = try RuntimeInterfaceExportWriter.write(
                    items,
                    as: group,
                    format: configuration.format(for: group),
                    to: configuration.directory,
                    imageName: configuration.imageName,
                )
                for (failedItem, writeError) in writeResult.failedItems {
                    reporter.send(.objectFailed(failedItem.object, writeError))
                }
                writtenCountsByGroup[group] = writeResult.writtenCount
                writeFailed += writeResult.failedItems.count
            } catch {
                writeFailed += items.count
                writingFailure = writingFailure ?? error
            }
        }

        let writtenObjCCount = writtenCountsByGroup[.objectiveC, default: 0]
        let writtenSwiftCount = writtenCountsByGroup[.swift, default: 0]
        let writtenCPlusPlusCount = writtenCountsByGroup[.cPlusPlus, default: 0]
        let writtenCount = writtenObjCCount + writtenSwiftCount + writtenCPlusPlusCount

        if configuration.includeMetadata {
            do {
                let module = try await dispatch(
                    ExportModuleInfoCommand(
                        imagePath: configuration.imagePath,
                        imageName: configuration.imageName
                    )
                )
                let metadata = RuntimeInterfaceExportMetadata.make(
                    configuration: configuration,
                    module: module,
                    objcInterfaceCount: writtenObjCCount,
                    swiftInterfaceCount: writtenSwiftCount,
                    cPlusPlusInterfaceCount: writtenCPlusPlusCount,
                    succeeded: writtenCount,
                    failed: failed + writeFailed,
                )
                try RuntimeInterfaceExportWriter.writeMetadata(metadata, to: configuration.directory)
            } catch {
                writingFailure = writingFailure ?? error
            }
        }

        if let writingFailure {
            reporter.send(.phaseFailed(.writing, writingFailure))
        } else {
            reporter.send(.phaseCompleted(.writing))
        }

        let duration = CFAbsoluteTimeGetCurrent() - startTime
        let result = RuntimeInterfaceExportResult(
            succeeded: writtenCount,
            failed: failed + writeFailed,
            totalDuration: duration,
            objcCount: writtenObjCCount,
            swiftCount: writtenSwiftCount,
            cPlusPlusCount: writtenCPlusPlusCount,
        )
        reporter.send(.completed(result))
    }
}
