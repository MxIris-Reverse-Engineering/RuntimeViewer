#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// Checkpoint C2 of proposal `index-memory-slimming`: what printing AppKit's
/// Objective-C declarations costs once its index keeps only records and each
/// declaration is parsed as it is printed.
///
/// One run, in a process of its own (an exit test), times:
///
/// - AppKit's Find corpus build, three times, the corpus evicted between
///   them;
/// - every Objective-C class, protocol and category of AppKit printed alone
///   through the engine, as the content pane and an export ask for it, over
///   two passes. The 99th percentile of the classes' durations is the
///   reading for opening a class; the sum over every Objective-C
///   declaration of a pass is what an export spends on its Objective-C part.
///
/// Run it with `RUNTIMEVIEWER_OBJC_PRINT_TIMING_DIRECTORY` naming a directory
/// and `RUNTIMEVIEWER_OBJC_PRINT_TIMING_LABEL` naming the build timed
/// (`before`, `after`); each run appends its readings to `results.txt`
/// there, one `<label>.<key>=<value>` line each. Without the directory it does
/// not run. Time a Release build (`-c release -Xswiftc -enable-testing`), and
/// the two builds compared on the same machine one after the other: the
/// readings are only worth their comparison.
@Suite(
    "Objective-C print timing acceptance",
    .serialized,
    .enabled(if: ObjCPrintTimingAcceptance.directoryURL != nil, "set RUNTIMEVIEWER_OBJC_PRINT_TIMING_DIRECTORY to run")
)
struct ObjCPrintTimingAcceptanceTests {
    @Test("AppKit's corpus build and each of its Objective-C declarations printed alone, timed")
    func timesAppKit() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
            try await ObjCPrintTimingAcceptance.measure()
        }
        if let standardOutputContent = result?.standardOutputContent {
            print(String(decoding: standardOutputContent, as: UTF8.self), terminator: "")
        }
    }
}

enum ObjCPrintTimingAcceptance {
    static let directoryEnvironmentKey = "RUNTIMEVIEWER_OBJC_PRINT_TIMING_DIRECTORY"

    static let labelEnvironmentKey = "RUNTIMEVIEWER_OBJC_PRINT_TIMING_LABEL"

    /// AppKit as dyld reports it: its objects carry this path.
    static let imagePath = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"

    static let corpusBuildCount = 3

    static let printPassCount = 2

    static var directoryURL: URL? {
        guard let path = ProcessInfo.processInfo.environment[directoryEnvironmentKey], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func measure() async throws {
        let directoryURL = try #require(directoryURL)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let label = ProcessInfo.processInfo.environment[labelEnvironmentKey].flatMap { $0.isEmpty ? nil : $0 } ?? "unlabeled"
        var recordedLines: [String] = []
        func record(_ key: String, _ value: String) {
            let line = "\(label).\(key)=\(value)"
            print(line)
            recordedLines.append(line)
        }

        let engine = RuntimeEngine(source: .local, engineID: "objc-print-timing")
        try await engine.connect()
        // A build's corpus stays in memory until it is evicted below.
        try await engine.setInterfaceCorpusResidentByteLimit(.max)
        try await engine.loadImage(at: imagePath)
        let objects = try await engine.objects(in: imagePath).flatMap(\.corpusFamily)
        record("started", ISO8601DateFormatter().string(from: Date()))

        let clock = ContinuousClock()
        for buildNumber in 1 ... corpusBuildCount {
            let startInstant = clock.now
            let summary = try await engine.buildInterfaceCorpus(for: imagePath, transformer: .default)
            record("corpus-build-\(buildNumber).seconds", seconds(clock.now - startInstant))
            record("corpus-build-\(buildNumber).objects", "\(summary.objectCount)")
            try await engine.evictInterfaceCorpus(for: imagePath)
        }

        let objectiveCObjects = objects.filter { object in
            if case .objc = object.kind { true } else { false }
        }
        for passNumber in 1 ... printPassCount {
            var classDurations: [Duration] = []
            var totalDuration = Duration.zero
            var printedCount = 0
            for object in objectiveCObjects {
                let startInstant = clock.now
                let interface = try await engine.interface(for: object, options: RuntimeObjectInterface.GenerationOptions())
                let duration = clock.now - startInstant
                totalDuration += duration
                if interface != nil {
                    printedCount += 1
                }
                if case .objc(.type(.class)) = object.kind {
                    classDurations.append(duration)
                }
            }
            classDurations.sort()
            record("print-pass-\(passNumber).objc-declarations", "\(objectiveCObjects.count)")
            record("print-pass-\(passNumber).objc-printed", "\(printedCount)")
            record("print-pass-\(passNumber).objc-total-seconds", seconds(totalDuration))
            record("print-pass-\(passNumber).classes", "\(classDurations.count)")
            for percentile in [50, 90, 99] {
                record("print-pass-\(passNumber).class-p\(percentile)-milliseconds", milliseconds(value(atPercentile: percentile, of: classDurations)))
            }
            record("print-pass-\(passNumber).class-max-milliseconds", milliseconds(classDurations.last ?? .zero))
        }

        let resultsURL = directoryURL.appendingPathComponent("results.txt")
        let text = recordedLines.joined(separator: "\n") + "\n"
        if let handle = try? FileHandle(forWritingTo: resultsURL) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        } else {
            try Data(text.utf8).write(to: resultsURL)
        }
        withExtendedLifetime(engine) {}
    }

    /// The nearest-rank `percentile` of `sortedDurations`, zero for none.
    private static func value(atPercentile percentile: Int, of sortedDurations: [Duration]) -> Duration {
        guard !sortedDurations.isEmpty else { return .zero }
        let rank = Int((Double(percentile) / 100 * Double(sortedDurations.count)).rounded(.up))
        return sortedDurations[min(max(rank, 1), sortedDurations.count) - 1]
    }

    private static func seconds(_ duration: Duration) -> String {
        String(format: "%.3f", Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
    }

    private static func milliseconds(_ duration: Duration) -> String {
        String(format: "%.3f", (Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18) * 1000)
    }
}
#endif
