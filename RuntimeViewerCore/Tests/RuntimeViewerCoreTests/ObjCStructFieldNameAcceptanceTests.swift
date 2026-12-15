#if os(macOS)
import Foundation
import Testing
@testable import RuntimeViewerCore

/// Checkpoint C1 of proposal `objc-struct-field-names-from-shared-cache`:
/// structs of real frameworks print the field names the rest of this Mac's
/// dyld shared cache gives them, and the first struct an engine prints waits
/// at most a second longer than the next one for the harvest.
///
/// One run, in a process of its own (an exit test) so that the engine's
/// harvest starts with this measurement, prints through an in-process
/// `.local` engine:
///
/// - Foundation's `CGPoint` first — Foundation has no `CGPoint` instance
///   variable of its own, so its names come from the harvest — timed;
/// - QuartzCore's `CATransform3D` next, timed: the harvest is done by then;
/// - CoreFoundation's `_NSRange`.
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
    @Test("Real frameworks' structs print borrowed field names, and the first print waits at most a second for them")
    func printsBorrowedFieldNames() async {
        let result = await #expect(processExitsWith: .success, observing: [\.standardOutputContent, \.standardErrorContent]) {
            try await ObjCStructFieldNameAcceptance.measure()
        }
        if let standardOutputContent = result?.standardOutputContent {
            print(String(decoding: standardOutputContent, as: UTF8.self), terminator: "")
        }
        // A crash in the child shows only as an exit status; its backtrace is here.
        if let result {
            if case .exitCode(let exitCode) = result.exitStatus, exitCode == EXIT_SUCCESS {
                return
            }
            print(String(decoding: result.standardErrorContent, as: UTF8.self), terminator: "")
        }
    }
}

enum ObjCStructFieldNameAcceptance {
    static let environmentKey = "RUNTIMEVIEWER_STRUCT_FIELD_NAME_ACCEPTANCE"

    static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    static let quartzCorePath = "/System/Library/Frameworks/QuartzCore.framework/Versions/A/QuartzCore"

    static let coreFoundationPath = "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"

    /// How much longer the first struct print may take than the second.
    static let firstPrintAllowance: Duration = .seconds(1)

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment[environmentKey] == "1"
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func measure() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "struct-field-name-acceptance")
        try await engine.connect()
        for imagePath in [foundationPath, quartzCorePath, coreFoundationPath] {
            try await engine.loadImage(at: imagePath)
        }

        let clock = ContinuousClock()
        let firstStartInstant = clock.now
        let pointText = try await structText(named: "CGPoint", in: foundationPath, engine: engine)
        let firstPrintDuration = clock.now - firstStartInstant

        let secondStartInstant = clock.now
        let transformText = try await structText(named: "CATransform3D", in: quartzCorePath, engine: engine)
        let secondPrintDuration = clock.now - secondStartInstant

        let rangeText = try await structText(named: "_NSRange", in: coreFoundationPath, engine: engine)

        print("first-print.seconds=\(seconds(firstPrintDuration))")
        print("second-print.seconds=\(seconds(secondPrintDuration))")
        print("first-print-extra.seconds=\(seconds(firstPrintDuration - secondPrintDuration))")
        print("Foundation.CGPoint:\n\(pointText)")
        print("QuartzCore.CATransform3D:\n\(transformText)")
        print("CoreFoundation._NSRange:\n\(rangeText)")

        var failures: [String] = []
        if !(pointText.contains("double x;") && pointText.contains("double y;")) {
            failures.append("Foundation's CGPoint has no x / y")
        }
        if !(transformText.contains("double m11;") && transformText.contains("double m44;")) {
            failures.append("QuartzCore's CATransform3D has no m11 / m44")
        }
        if !(rangeText.contains("unsigned long long location;") && rangeText.contains("unsigned long long length;")) {
            failures.append("CoreFoundation's _NSRange has no location / length")
        }
        if firstPrintDuration - secondPrintDuration > firstPrintAllowance {
            failures.append("the first struct print took \(seconds(firstPrintDuration - secondPrintDuration)) s longer than the second")
        }
        withExtendedLifetime(engine) {}
        guard failures.isEmpty else {
            throw Failure(description: failures.joined(separator: "; "))
        }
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
