#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// Checkpoint C1 of proposal `objc-struct-field-names-from-shared-cache`:
/// structs of real frameworks print the field names the rest of this Mac's
/// dyld shared cache gives them, a struct printed once the engine's harvest
/// is done waits no longer than any other, and harvesting the whole cache
/// takes at most 2.5 seconds.
///
/// One run, in a process of its own (an exit test) so that the engine's
/// harvest starts with this measurement, through an in-process `.local`
/// engine:
///
/// - loading Foundation, QuartzCore and CoreFoundation builds the engine's
///   first sections, which starts its harvest; the run then waits for the
///   harvest, timed;
/// - Foundation's `CGPoint` is printed first — Foundation has no `CGPoint`
///   instance variable of its own, so its names come from the harvest —
///   then QuartzCore's `CATransform3D`, both timed, then CoreFoundation's
///   `_NSRange`;
/// - last, the whole cache is harvested once more on its own — directly, not
///   through the process's shared harvest, which is done by then — timed.
///
/// Run it with `RUNTIMEVIEWER_STRUCT_FIELD_NAME_ACCEPTANCE=1`, in a Release
/// build (`-c release -Xswiftc -enable-testing`): a Debug build reads the
/// cache about five times slower, which says nothing about what users wait.
@Suite(
    "Struct field name acceptance",
    .serialized,
    .enabled(if: ObjCStructFieldNameAcceptance.isEnabled, "set RUNTIMEVIEWER_STRUCT_FIELD_NAME_ACCEPTANCE=1 to run")
)
struct ObjCStructFieldNameAcceptanceTests {
    @Test("Real frameworks' structs print borrowed field names, a print after the harvest waits for nothing, and the harvest takes at most 2.5 seconds")
    func printsBorrowedFieldNames() async {
        let reportURL = ObjCStructFieldNameAcceptance.reportURL(forParentProcess: getpid())
        try? FileManager.default.removeItem(at: reportURL)
        defer { try? FileManager.default.removeItem(at: reportURL) }

        await #expect(processExitsWith: .success) {
            await ObjCStructFieldNameAcceptance.measure()
        }
        // The child appends each measurement and failure to the report file
        // the moment it takes it: a failed exit test returns no result, and an
        // output stream the test does not observe goes nowhere. A child that
        // crashes leaves the lines it wrote before.
        if let report = try? String(contentsOf: reportURL, encoding: .utf8), !report.isEmpty {
            print(report, terminator: "")
        } else {
            print("The acceptance child wrote no report line: it ended before its first measurement.")
        }
    }
}

enum ObjCStructFieldNameAcceptance {
    static let environmentKey = "RUNTIMEVIEWER_STRUCT_FIELD_NAME_ACCEPTANCE"

    static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    static let quartzCorePath = "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore"

    static let coreFoundationPath = "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"

    /// How much longer the first struct print after the harvest may take than
    /// the second.
    static let firstPrintAllowance: Duration = .milliseconds(250)

    /// How long harvesting the whole cache may take.
    static let harvestAllowance: Duration = .milliseconds(2500)

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment[environmentKey] == "1"
    }

    /// Where the child started by the test process `parentProcessIdentifier`
    /// writes its report: both find it without passing anything to the other.
    static func reportURL(forParentProcess parentProcessIdentifier: pid_t) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("runtime-viewer-struct-field-name-acceptance-\(parentProcessIdentifier).txt")
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The child's measurements and failures, printed and appended to the
    /// report file as they come.
    private final class Report {
        private(set) var failures: [String] = []

        private let reportFileHandle: FileHandle?

        init() {
            let reportURL = ObjCStructFieldNameAcceptance.reportURL(forParentProcess: getppid())
            FileManager.default.createFile(atPath: reportURL.path, contents: nil)
            reportFileHandle = try? FileHandle(forWritingTo: reportURL)
        }

        /// Prints `line` and appends it to the report file at once, so a crash
        /// later on keeps it.
        func record(_ line: String) {
            print(line)
            try? reportFileHandle?.write(contentsOf: Data((line + "\n").utf8))
        }

        func fail(_ failure: String) {
            failures.append(failure)
            record("FAILED: \(failure)")
        }

        /// Closes the report and ends the process, unsuccessfully when
        /// anything failed: an error thrown out of an exit test ends it with
        /// a trap that tells nothing.
        func finish() -> Never {
            record(failures.isEmpty ? "PASSED" : "FAILED: \(failures.count) check(s)")
            try? reportFileHandle?.close()
            fflush(stdout)
            exit(failures.isEmpty ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }

    static func measure() async {
        let report = Report()
        do {
            try await measure(into: report)
        } catch {
            report.fail("\(error)")
        }
        report.finish()
    }

    private static func measure(into report: Report) async throws {
        let engine = RuntimeEngine(source: .local, engineID: "struct-field-name-acceptance")
        try await engine.connect()
        // Another module reads an actor's constant only across the actor.
        let objcSectionFactory = await engine.objcSectionFactory
        guard let factory = objcSectionFactory as? RuntimeObjCSectionFactory<RuntimeLoadedImageReading> else {
            throw Failure(description: "the .local engine's Objective-C section factory reads no loaded images: \(type(of: objcSectionFactory))")
        }

        let clock = ContinuousClock()
        let loadStartInstant = clock.now
        for imagePath in [foundationPath, quartzCorePath, coreFoundationPath] {
            try await engine.loadImage(at: imagePath)
        }
        report.record("load-images.seconds=\(seconds(clock.now - loadStartInstant))")

        let harvestWaitStartInstant = clock.now
        let engineFieldNameIndex = await factory.fieldNameIndex()
        report.record("wait-for-engine-harvest.seconds=\(seconds(clock.now - harvestWaitStartInstant))")
        if engineFieldNameIndex.isEmpty {
            report.fail("the engine's harvest found no named definition")
        }

        let firstStartInstant = clock.now
        let pointText = try await structText(named: "CGPoint", in: foundationPath, engine: engine)
        let firstPrintDuration = clock.now - firstStartInstant

        let secondStartInstant = clock.now
        let transformText = try await structText(named: "CATransform3D", in: quartzCorePath, engine: engine)
        let secondPrintDuration = clock.now - secondStartInstant

        let rangeText = try await structText(named: "_NSRange", in: coreFoundationPath, engine: engine)

        report.record("first-print.seconds=\(seconds(firstPrintDuration))")
        report.record("second-print.seconds=\(seconds(secondPrintDuration))")
        report.record("first-print-extra.seconds=\(seconds(firstPrintDuration - secondPrintDuration))")
        report.record("Foundation.CGPoint:\n\(pointText)")
        report.record("QuartzCore.CATransform3D:\n\(transformText)")
        report.record("CoreFoundation._NSRange:\n\(rangeText)")

        if !(pointText.contains("double x;") && pointText.contains("double y;")) {
            report.fail("Foundation's CGPoint has no x / y")
        }
        if !(transformText.contains("double m11;") && transformText.contains("double m44;")) {
            report.fail("QuartzCore's CATransform3D has no m11 / m44")
        }
        if !(rangeText.contains("unsigned long long location;") && rangeText.contains("unsigned long long length;")) {
            report.fail("CoreFoundation's _NSRange has no location / length")
        }
        if firstPrintDuration - secondPrintDuration > firstPrintAllowance {
            report.fail("the first struct print after the harvest took \(seconds(firstPrintDuration - secondPrintDuration)) s longer than the second, more than \(seconds(firstPrintAllowance)) s")
        }

        let listingStartInstant = clock.now
        let cacheImageFiles = RuntimeProcessImageCatalog().sharedCacheImageFiles()?.imageFiles ?? []
        let listingDuration = clock.now - listingStartInstant
        let harvestStartInstant = clock.now
        let separateFieldNameIndex = ObjCFieldNameIndex.harvestingInstanceVariables(ofSharedCacheImages: cacheImageFiles)
        let harvestDuration = clock.now - harvestStartInstant
        report.record("separate-harvest.images=\(cacheImageFiles.count)")
        report.record("separate-harvest.list-images.seconds=\(seconds(listingDuration))")
        report.record("separate-harvest.seconds=\(seconds(harvestDuration))")
        if listingDuration + harvestDuration > harvestAllowance {
            report.fail("listing and harvesting the whole cache took \(seconds(listingDuration + harvestDuration)) s, more than \(seconds(harvestAllowance)) s")
        }
        if separateFieldNameIndex != engineFieldNameIndex {
            report.fail("the separate harvest found other field names than the engine's")
        }
        withExtendedLifetime(engine) {}
    }

    /// The printed declaration of the C struct named `name` that `imagePath`
    /// lists.
    private static func structText(named name: String, in imagePath: String, engine: RuntimeEngine) async throws -> String {
        let objects = try await engine.objects(in: imagePath).flatMap(\.corpusFamily)
        guard let object = objects.first(where: { $0.name == name && $0.kind == .c(.struct) }) else {
            throw Failure(description: "\(imagePath) lists no struct \(name)")
        }
        guard let interface = try await engine.interface(for: object, options: RuntimeObjectInterface.GenerationOptions()) else {
            throw Failure(description: "\(name) in \(imagePath) printed nothing")
        }
        return interface.interfaceString.string
    }

    private static func seconds(_ duration: Duration) -> String {
        String(format: "%.3f", Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
    }
}
#endif
