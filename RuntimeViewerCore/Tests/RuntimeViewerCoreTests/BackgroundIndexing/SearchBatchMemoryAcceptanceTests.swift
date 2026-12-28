#if os(macOS)
import Combine
import Darwin
import Foundation
import Testing
@testable import RuntimeViewerCore

/// Checkpoint C1 of proposal `corpus-first-search-indexing`: how much a
/// background indexing batch over TextEdit's dependencies five levels deep
/// leaves resident in the process serving the engine.
///
/// Three runs, each a process of its own (an exit test), so that what one run
/// freed is not reused by the next and does not move its readings:
///
/// 1. `indexBatchMemory` — an `.index` batch, today's batches: every image
///    indexed and kept. Its end-of-batch reading is recorded beside runs 2
///    and 3, which are held to fixed limits (below).
/// 2. `searchBatchBuildingCorporaMemory` — a `.search` batch with empty
///    derived data: every image indexed, its corpus printed and stored, the
///    dependencies' indexes removed.
/// 3. `searchBatchReadingCorporaBackMemory` — the same `.search` batch again
///    over the derived data run 2 left: every corpus read back, nothing
///    indexed, nothing loaded.
///
/// The 24 libraries the batches start from are TextEdit's direct
/// dependencies: a test process cannot load TextEdit itself. Runs 2 and 3
/// treat them as dependencies — roots that keep no index
/// (`startBatch(roots:maxConcurrency:reason:mode:indexKeepingImagePaths:)`
/// with none) — to stand for a batch rooted at TextEdit, five levels deep, so
/// their reading at the end of the batch is what is compared with run 1's.
///
/// Runs 2 and 3 of the full batch are held to their shares of what run 1 left
/// when proposal 0124 set the limits, 364.1 MB
/// (`corpusFirstSearchIndexBatchEndMallocBytes`): at most 35% and 20% of it.
/// Proposal `index-memory-slimming` then made run 1 itself much smaller, which
/// would have tightened limits drawn from the run beside them; their ratio to
/// the same directory's run 1 is still recorded. A smoke run, a different
/// batch, compares with the same directory's run 1 as before.
///
/// Run them in this order, one `swift test --filter` each, with
/// `RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY` naming one directory for all
/// three: runs 2 and 3 keep their derived data in it (`DerivedData`), every run
/// appends its readings to `results.txt` there, and runs 2 and 3 record theirs
/// beside run 1's (a smoke run is held to run 1's). Without the variable none
/// of them runs: run 2 prints several
/// hundred corpora. `RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_SMOKE=1` runs a small
/// batch instead, to try the three out; `RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_GRAPH=1`
/// has run 2 save a memory graph (`leaks --forkCorpse`) of what it leaves;
/// `RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_PEAK_GRAPH=<item count>` has run 3 save one
/// while it restores and one after.
@Suite(
    "Search batch memory acceptance",
    .serialized,
    .enabled(if: SearchBatchMemoryAcceptance.directoryURL != nil, "set RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY to run")
)
struct SearchBatchMemoryAcceptanceTests {
    @Test("an index batch over TextEdit's dependencies, recorded beside the search batches")
    func indexBatchMemory() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            try await SearchBatchMemoryAcceptance.measure(.index)
        }
        SearchBatchMemoryAcceptance.echo(result?.standardOutputContent)
    }

    @Test("a search batch printing every corpus leaves at most 35% of what the index batch left in proposal 0124")
    func searchBatchBuildingCorporaMemory() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            try await SearchBatchMemoryAcceptance.measure(.searchBuildingCorpora)
        }
        SearchBatchMemoryAcceptance.echo(result?.standardOutputContent)
    }

    @Test("a search batch reading every corpus back loads nothing and leaves at most 20% of what the index batch left in proposal 0124")
    func searchBatchReadingCorporaBackMemory() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            try await SearchBatchMemoryAcceptance.measure(.searchReadingCorporaBack)
        }
        SearchBatchMemoryAcceptance.echo(result?.standardOutputContent)
    }
}

enum SearchBatchMemoryAcceptance {
    enum Run: String {
        case index
        case searchBuildingCorpora = "search-building"
        case searchReadingCorporaBack = "search-reading-back"
    }

    static let directoryEnvironmentKey = "RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY"
    static let smokeEnvironmentKey = "RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_SMOKE"
    static let memoryGraphEnvironmentKey = "RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_GRAPH"
    /// Run 3 only: the number of finished items at which to save a memory
    /// graph of the restoring batch (`restoring-peak.memgraph`), with another
    /// once the batch has ended (`restoring-end.memgraph`).
    static let peakMemoryGraphEnvironmentKey = "RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_PEAK_GRAPH"

    /// The images TextEdit links, from
    /// `dyld_info -dependents /System/Applications/TextEdit.app/Contents/MacOS/TextEdit`
    /// (arm64e slice) on the Mac Studio Ultra, macOS 27.2.1, 2026-12-08. TextEdit
    /// itself is an executable, which a test process cannot `dlopen`; these 24
    /// four levels deep reach what TextEdit does five levels deep.
    static let textEditDependencyPaths = [
        "/System/Library/Frameworks/Cocoa.framework/Versions/A/Cocoa",
        "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
        "/usr/lib/libobjc.A.dylib",
        "/usr/lib/libSystem.B.dylib",
        "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
        "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
        "/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics",
        "/System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers",
        "/System/Library/PrivateFrameworks/RecapPerformanceTesting.framework/Versions/A/RecapPerformanceTesting",
        "/usr/lib/swift/libswiftCore.dylib",
        "/usr/lib/swift/libswiftCoreFoundation.dylib",
        "/usr/lib/swift/libswiftCoreImage.dylib",
        "/usr/lib/swift/libswiftDispatch.dylib",
        "/usr/lib/swift/libswiftIOKit.dylib",
        "/usr/lib/swift/libswiftMetal.dylib",
        "/usr/lib/swift/libswiftOSLog.dylib",
        "/usr/lib/swift/libswiftObjectiveC.dylib",
        "/usr/lib/swift/libswiftQuartzCore.dylib",
        "/usr/lib/swift/libswiftSpatial.dylib",
        "/usr/lib/swift/libswiftUniformTypeIdentifiers.dylib",
        "/usr/lib/swift/libswiftXPC.dylib",
        "/usr/lib/swift/libswift_Builtin_float.dylib",
        "/usr/lib/swift/libswiftos.dylib",
        "/usr/lib/swift/libswiftsimd.dylib",
    ]

    static let textEditDependencyDepth = 4

    /// The smoke run's roots, one level deep: AppKit so that the text search
    /// finds `NSWindow`.
    static let smokeRootPaths = [
        "/usr/lib/libobjc.A.dylib",
        "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
    ]

    static let smokeDepth = 1

    static let maxConcurrency = 4

    /// The app's default for Settings › Search's resident corpus limit.
    static let residentCorpusByteLimit = 64 * 1024 * 1024

    static let searchText = "NSWindow"

    /// What run 1 of the full batch left at its end when proposal 0124
    /// (`corpus-first-search-indexing`) drew the limits of runs 2 and 3:
    /// 364.1 MB of malloc, its checkpoint C1's reading on the Mac Studio
    /// Ultra. The limits stay shares of this figure, not of the index run
    /// beside them, which proposal `index-memory-slimming` made smaller.
    static let corpusFirstSearchIndexBatchEndMallocBytes = Int(364.1 * 1_048_576)

    /// Run 2's limit at the end of the batch, as a share of the reference.
    static let searchBuildingCorporaEndShare = 0.35

    /// Run 3's limit at the end of the batch, as a share of the reference.
    static let searchReadingCorporaBackEndShare = 0.20

    static var directoryURL: URL? {
        guard let path = ProcessInfo.processInfo.environment[directoryEnvironmentKey], !path.isEmpty else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func echo(_ standardOutputContent: [UInt8]?) {
        guard let standardOutputContent else { return }
        print(String(decoding: standardOutputContent, as: UTF8.self), terminator: "")
    }

    // MARK: - A run

    static func measure(_ run: Run) async throws {
        let directoryURL = try #require(directoryURL)
        let isSmoke = ProcessInfo.processInfo.environment[smokeEnvironmentKey] == "1"
        let rootPaths = isSmoke ? smokeRootPaths : textEditDependencyPaths
        let depth = isSmoke ? smokeDepth : textEditDependencyDepth
        let results = ResultsFile(url: directoryURL.appendingPathComponent("results.txt"), run: run)
        let derivedDataURL = directoryURL.appendingPathComponent("DerivedData", isDirectory: true)

        results.record("started", ISO8601DateFormatter().string(from: Date()))
        results.record("roots", "\(rootPaths.count)")
        results.record("depth", "\(depth)")
        results.record("max-concurrency", "\(maxConcurrency)")

        // Only images loaded in this process can be walked, so the roots are
        // loaded first, with everything they link.
        var unloadedRootPaths: [String] = []
        for rootPath in rootPaths {
            do {
                try DyldUtilities.loadImage(at: rootPath)
            } catch {
                unloadedRootPaths.append(rootPath)
            }
        }
        results.record("roots-not-loaded", unloadedRootPaths.isEmpty ? "none" : unloadedRootPaths.joined(separator: ","))

        let engine = RuntimeEngine(source: .local, engineID: "search-batch-memory." + run.rawValue)
        try await engine.connect()
        if run != .index {
            let derivedDataFileCount = regularFileCount(in: derivedDataURL)
            results.record("derived-data-files-before", "\(derivedDataFileCount)")
            if run == .searchBuildingCorpora {
                #expect(derivedDataFileCount == 0, "run 2 is to start without derived data; \(derivedDataURL.path) holds \(derivedDataFileCount) files")
            } else {
                #expect(derivedDataFileCount > 0, "run 3 reads back what run 2 stored in \(derivedDataURL.path); it is empty")
            }
            await engine.useDerivedDataStore(derivedDataStore(at: derivedDataURL))
        }
        try await engine.setInterfaceCorpusResidentByteLimit(residentCorpusByteLimit)

        let tally = SearchPreparationTally()
        let subscription = engine.imageDidBecomeSearchablePublisher.sink { value in
            tally.add(value.result)
        }
        defer { subscription.cancel() }

        try await Task.sleep(for: .seconds(1))
        let before = MemoryReading.now()
        let loadedImageCountBefore = Int(_dyld_image_count())
        let loadedImagePathsBefore = loadedImagePaths()
        results.record(before, as: "before")
        results.record("dyld-images-before", "\(loadedImageCountBefore)")

        let sampler = PeakSampler()
        sampler.start()
        let clock = ContinuousClock()
        let startInstant = clock.now
        let mode: RuntimeIndexingBatchMode = run == .index ? .index : .search(transformer: .default, keepsDependencyIndexes: false)
        let batch = try await runBatch(
            on: engine,
            roots: rootPaths.map { RuntimeIndexingBatchRoot(imagePath: $0, depth: depth) },
            mode: mode,
            progressURL: directoryURL.appendingPathComponent("progress-\(run.rawValue).txt"),
            startInstant: startInstant,
            memoryGraphPoint: peakMemoryGraphPoint(for: run, in: directoryURL, results: results)
        )
        let elapsed = clock.now - startInstant
        let peak = sampler.stop()
        let end = MemoryReading.now()
        let loadedImageCountAfter = Int(_dyld_image_count())
        // Only the batch's images count: indexing an image, as run 1 does,
        // has the Objective-C runtime load `libobjc-trampolines.dylib` on
        // first use.
        let loadedBatchImagePaths = loadedImagePaths()
            .subtracting(loadedImagePathsBefore)
            .intersection(batch.items.map(\.id))
        if peakMemoryGraphPoint(for: run, in: directoryURL, results: results) != nil {
            let graphURL = directoryURL.appendingPathComponent("restoring-end.memgraph")
            let status = saveMemoryGraph(to: graphURL)
            results.record("memory-graph-end", "\(graphURL.path) (leaks exit status \(status))")
        }

        let failedItems = batch.items.filter { if case .failed = $0.state { return true } else { return false } }
        results.record("mode", batch.mode == .index ? "index" : "search")
        results.record("items", "\(batch.totalCount)")
        results.record("completed", "\(batch.succeededCount)")
        results.record("failed", "\(failedItems.count)")
        results.record("cancelled", "\(batch.items.filter { $0.state == .cancelled }.count)")
        for failedItem in failedItems.prefix(10) {
            results.record("failed-item", "\(failedItem.id): \(failedItem.state)")
        }
        results.record("elapsed-seconds", String(format: "%.1f", Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18))
        results.record(end, as: "end")
        results.record(peak, as: "peak")
        results.record("dyld-images-after", "\(loadedImageCountAfter)")
        results.record("dyld-images-loaded-by-batch", "\(loadedImageCountAfter - loadedImageCountBefore)")
        results.record("batch-images-dlopened-by-batch", "\(loadedBatchImagePaths.count)")
        results.record("batch-images-dlopened-by-batch-paths", loadedBatchImagePaths.isEmpty ? "none" : loadedBatchImagePaths.sorted().joined(separator: ","))
        results.record("prepared-restored", "\(tally.restoredCount)")
        results.record("prepared-built-index-kept", "\(tally.builtKeepingIndexCount)")
        results.record("prepared-built-index-removed", "\(tally.builtRemovingIndexCount)")
        let indexedImagePaths = try await engine.indexedImagePathList()
        results.record("indexed-images-after", "\(indexedImagePaths.count)")
        let canonicalRootPaths = Set(rootPaths.map { engine.canonicalImagePath($0) })
        let indexedRootCount = indexedImagePaths.filter { canonicalRootPaths.contains($0) }.count
        results.record("stand-in-images-indexed-at-end", "\(indexedRootCount) of \(rootPaths.count)")

        try await Task.sleep(for: .seconds(3))
        let settled = MemoryReading.now()
        results.record(settled, as: "settled")

        guard run != .index else {
            withExtendedLifetime(engine) {}
            return
        }

        // The stand-ins are dependencies here: none keeps its index.
        #expect(indexedRootCount == 0, "\(indexedRootCount) of TextEdit's direct dependencies are still indexed")
        let searchableImagePaths = try await engine.searchableImagePathList()
        results.record("searchable-images", "\(searchableImagePaths.count)")

        if run == .searchBuildingCorpora, ProcessInfo.processInfo.environment[memoryGraphEnvironmentKey] == "1" {
            let graphURL = directoryURL.appendingPathComponent("search-building.memgraph")
            let status = saveMemoryGraph(to: graphURL)
            results.record("memory-graph", "\(graphURL.path) (leaks exit status \(status))")
        }

        let search = try await searchInterfaces(for: searchText, on: engine)
        let afterSearch = MemoryReading.now()
        results.record("search-\(searchText)-matches", "\(search.totalMatchCount)")
        results.record("search-\(searchText)-scanned-images", "\(search.scannedImageCount)")
        results.record(afterSearch, as: "after-search")
        #expect(search.totalMatchCount > 0, "a text search for \(searchText) found nothing")

        // The same directory's index run, recorded for comparison; a smoke
        // run is held to it, the full batch to 0124's reading.
        let indexRunEndMallocBytes = results.indexRunEndMallocBytes()
        if let indexRunEndMallocBytes {
            results.record("index-run-end-malloc-mb", megabytes(indexRunEndMallocBytes))
            results.record("ratio-at-end-to-index-run", String(format: "%.3f", Double(end.mallocBytes) / Double(indexRunEndMallocBytes)))
        }
        let reference: Int
        if isSmoke {
            guard let indexRunEndMallocBytes else {
                results.record("verdict", "no index run in results.txt: nothing compared")
                withExtendedLifetime(engine) {}
                return
            }
            reference = indexRunEndMallocBytes
            results.record("reference", "this directory's index run")
        } else {
            reference = corpusFirstSearchIndexBatchEndMallocBytes
            results.record("reference", "proposal 0124's index run")
        }
        results.record("reference-malloc-mb", megabytes(reference))
        switch run {
        case .searchBuildingCorpora:
            let share = searchBuildingCorporaEndShare
            let ratio = Double(end.mallocBytes) / Double(reference)
            results.record("ratio-at-end", String(format: "%.3f", ratio))
            results.record("ratio-peak-during-batch", String(format: "%.3f", Double(peak.mallocBytes) / Double(reference)))
            results.record("limit-at-end-malloc-mb", megabytes(Int(Double(reference) * share)))
            results.record("verdict", ratio <= share ? "pass (≤ \(Int(share * 100))% at the end)" : "fail (> \(Int(share * 100))% at the end)")
            #expect(ratio <= share, "run 2 leaves \(end.mallocBytes) bytes in use, \(Int(ratio * 100))% of the reference \(reference)")
        case .searchReadingCorporaBack:
            // Measured at the end of the batch. While it runs, the reading
            // peaks at what reading back the largest corpus takes — its
            // decompressed sections and the corpus being decoded, about
            // 100 MB for AppKit's — which a search reading that corpus back
            // takes as well; the peak is recorded, not held to the limit.
            let share = searchReadingCorporaBackEndShare
            let ratio = Double(end.mallocBytes) / Double(reference)
            results.record("ratio-at-end", String(format: "%.3f", ratio))
            results.record("ratio-peak-during-batch", String(format: "%.3f", Double(peak.mallocBytes) / Double(reference)))
            results.record("limit-at-end-malloc-mb", megabytes(Int(Double(reference) * share)))
            results.record("verdict", ratio <= share && loadedBatchImagePaths.isEmpty ? "pass (≤ \(Int(share * 100))% at the end, nothing loaded)" : "fail")
            #expect(ratio <= share, "run 3 leaves \(end.mallocBytes) bytes in use, \(Int(ratio * 100))% of the reference \(reference)")
            #expect(loadedBatchImagePaths.isEmpty, "run 3 loaded \(loadedBatchImagePaths.sorted())")
            #expect(tally.builtKeepingIndexCount + tally.builtRemovingIndexCount == 0, "run 3 printed \(tally.builtKeepingIndexCount + tally.builtRemovingIndexCount) corpora instead of reading them back")
        case .index:
            break
        }
        withExtendedLifetime(engine) {}
    }

    // MARK: - Pieces

    /// The paths of the images dyld has loaded into this process.
    private static func loadedImagePaths() -> Set<String> {
        Set((0..<_dyld_image_count()).compactMap { index in
            _dyld_get_image_name(index).map { String(cString: $0) }
        })
    }

    /// What derived data the app's local service keeps, rooted at `url`: only
    /// shared cache images, as there.
    ///
    /// Not a `DerivedDataTestDirectory`, as `RuntimeViewerCore/Tests/AGENTS.md`
    /// asks of other tests: run 3 reads back what run 2 stored, and each run is
    /// a process of its own, so the store has to outlive a test — it lives in
    /// the directory `RUNTIMEVIEWER_SEARCH_BATCH_MEMORY_DIRECTORY` names, which
    /// only someone running the three by hand sets. It still never reaches the
    /// real location: the application URL and the root are both under that
    /// directory, and `cleansUpOnFirstUse` is off, so nothing outside it is
    /// touched.
    private static func derivedDataStore(at url: URL) -> RuntimeDerivedDataStore {
        RuntimeDerivedDataStore(
            location: RuntimeDerivedDataLocation(applicationURL: url.appendingPathComponent("RuntimeViewer.app", isDirectory: true), rootURL: url),
            system: DerivedDataTestIdentities.system,
            producer: DerivedDataTestIdentities.producer,
            isSharedCacheImage: { DyldUtilities.isInDyldSharedCache($0) },
            cleansUpOnFirstUse: false
        )
    }

    private static func runBatch(
        on engine: RuntimeEngine,
        roots: [RuntimeIndexingBatchRoot],
        mode: RuntimeIndexingBatchMode,
        progressURL: URL,
        startInstant: ContinuousClock.Instant,
        memoryGraphPoint: (finishedTaskCount: Int, url: URL, results: ResultsFile)? = nil
    ) async throws -> RuntimeIndexingBatch {
        let manager = await engine.backgroundIndexingManager
        let events = await manager.events
        // A search batch treats its roots as dependencies, keeping no index:
        // they stand in for TextEdit's direct dependencies.
        let identifier = try #require(await (mode == .index
            ? manager.startBatch(roots: roots, maxConcurrency: maxConcurrency, reason: .manual, mode: mode)
            : manager.startBatch(roots: roots, maxConcurrency: maxConcurrency, reason: .manual, mode: mode, indexKeepingImagePaths: [])))
        var finishedTaskCount = 0
        for await event in events {
            switch event {
            case .taskFinished(let batchID, _, _) where batchID == identifier:
                finishedTaskCount += 1
                if let memoryGraphPoint, finishedTaskCount == memoryGraphPoint.finishedTaskCount {
                    let reading = MemoryReading.now()
                    let status = saveMemoryGraph(to: memoryGraphPoint.url)
                    memoryGraphPoint.results.record("memory-graph-peak", "\(memoryGraphPoint.url.path) at \(finishedTaskCount) items, malloc in use \(megabytes(reading.mallocBytes)) MB (leaks exit status \(status))")
                }
                if finishedTaskCount % 20 == 0 {
                    let reading = MemoryReading.now()
                    let elapsed = ContinuousClock.now - startInstant
                    let line = "\(finishedTaskCount) tasks finished after \(elapsed.components.seconds) s; malloc in use \(megabytes(reading.mallocBytes)) MB, footprint \(megabytes(reading.footprintBytes)) MB\n"
                    try? Data(line.utf8).append(to: progressURL)
                }
            case .batchFinished(let batch) where batch.id == identifier,
                 .batchCancelled(let batch) where batch.id == identifier:
                return batch
            default:
                continue
            }
        }
        throw MeasurementError.batchNeverEnded
    }

    private static func searchInterfaces(for text: String, on engine: RuntimeEngine) async throws -> RuntimeInterfaceSearchSummary {
        try await engine.searchInterfaces(RuntimeInterfaceSearchQuery(text: text)) { _ in }
    }

    private static func peakMemoryGraphPoint(for run: Run, in directoryURL: URL, results: ResultsFile) -> (finishedTaskCount: Int, url: URL, results: ResultsFile)? {
        guard run == .searchReadingCorporaBack,
              let value = ProcessInfo.processInfo.environment[peakMemoryGraphEnvironmentKey],
              let finishedTaskCount = Int(value), finishedTaskCount > 0 else { return nil }
        return (finishedTaskCount, directoryURL.appendingPathComponent("restoring-peak.memgraph"), results)
    }

    private static func saveMemoryGraph(to url: URL) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/leaks")
        process.arguments = ["--forkCorpse", "--fullContent", "--outputGraph=\(url.path)", "\(getpid())"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private static func regularFileCount(in url: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey]) else { return 0 }
        var count = 0
        for case let fileURL as URL in enumerator where (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            count += 1
        }
        return count
    }

    static func megabytes(_ byteCount: Int) -> String {
        String(format: "%.1f", Double(byteCount) / 1_048_576)
    }

    enum MeasurementError: Error {
        case batchNeverEnded
    }
}

// MARK: - Readings

/// The bytes malloc has handed out and not taken back, over all of its
/// zones, and the process's physical footprint.
private struct MemoryReading {
    var mallocBytes: Int
    var footprintBytes: Int

    static func now() -> MemoryReading {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return MemoryReading(mallocBytes: statistics.size_in_use, footprintBytes: physicalFootprint())
    }

    private static func physicalFootprint() -> Int {
        var information = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &information) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { integerPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), integerPointer, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(information.phys_footprint) : -1
    }
}

/// The highest readings taken every quarter second while it runs.
private final class PeakSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak = MemoryReading(mallocBytes: 0, footprintBytes: 0)
    private var samplingTask: Task<Void, Never>?

    func start() {
        sample()
        samplingTask = Task.detached { [self] in
            while !Task.isCancelled {
                sample()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func stop() -> MemoryReading {
        samplingTask?.cancel()
        sample()
        return lock.withLock { peak }
    }

    private func sample() {
        let reading = MemoryReading.now()
        lock.withLock {
            peak.mallocBytes = max(peak.mallocBytes, reading.mallocBytes)
            peak.footprintBytes = max(peak.footprintBytes, reading.footprintBytes)
        }
    }
}

/// What `prepareImageForSearch` did, image by image.
private final class SearchPreparationTally: @unchecked Sendable {
    private let lock = NSLock()
    private var restored = 0
    private var builtKeepingIndex = 0
    private var builtRemovingIndex = 0

    func add(_ result: RuntimeSearchPreparationResult) {
        lock.withLock {
            switch result {
            case .restored: restored += 1
            case .built(_, isIndexed: true): builtKeepingIndex += 1
            case .built(_, isIndexed: false): builtRemovingIndex += 1
            }
        }
    }

    var restoredCount: Int { lock.withLock { restored } }
    var builtKeepingIndexCount: Int { lock.withLock { builtKeepingIndex } }
    var builtRemovingIndexCount: Int { lock.withLock { builtRemovingIndex } }
}

/// `results.txt`: one `<run>.<key>=<value>` line per reading, appended, and
/// printed as well.
private struct ResultsFile {
    let url: URL
    let run: SearchBatchMemoryAcceptance.Run

    func record(_ key: String, _ value: String) {
        let line = "\(run.rawValue).\(key)=\(value)"
        print(line)
        try? Data((line + "\n").utf8).append(to: url)
    }

    func record(_ reading: MemoryReading, as name: String) {
        record("\(name).malloc-bytes", "\(reading.mallocBytes)")
        record("\(name).malloc-mb", SearchBatchMemoryAcceptance.megabytes(reading.mallocBytes))
        record("\(name).footprint-mb", SearchBatchMemoryAcceptance.megabytes(reading.footprintBytes))
    }

    /// The end-of-batch malloc reading the latest index run recorded.
    func indexRunEndMallocBytes() -> Int? {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let prefix = "\(SearchBatchMemoryAcceptance.Run.index.rawValue).end.malloc-bytes="
        return contents.split(separator: "\n").last { $0.hasPrefix(prefix) }.flatMap { Int($0.dropFirst(prefix.count)) }
    }
}

extension Data {
    fileprivate func append(to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: self)
    }
}
#endif
