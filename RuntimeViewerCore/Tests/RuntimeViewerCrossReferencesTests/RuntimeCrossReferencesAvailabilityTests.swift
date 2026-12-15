import Testing
import Foundation
@testable import RuntimeViewerCore
import RuntimeViewerCommunication
@testable import RuntimeViewerCrossReferences

/// Whether a build carries cross references is decided by one switch, the
/// `SwiftDisassembler` trait, and read through one constant,
/// `RuntimeCrossReferences.isAvailable` (proposal
/// `cross-references-official-builds-only`). These suites pin what each value
/// means; they run in both configurations — `swift test` and
/// `swift test --traits SwiftDisassembler` — and each test says which one it
/// is about.
@Suite("Cross references only in builds with the analysis")
struct RuntimeCrossReferencesAvailabilityTests {
    @Test("isAvailable is true exactly when the build links swift-disassembler's analysis")
    func crossReferencesAreAvailableOnlyWithTheSwiftDisassemblerTrait() {
        // Read independently of the constant: whether the private library is
        // importable at all in this build of the test target.
        #if canImport(CrossReferenceAnalysis)
        let linksTheAnalysis = true
        #else
        let linksTheAnalysis = false
        #endif
        #if SwiftDisassembler
        let traitIsOn = true
        #else
        let traitIsOn = false
        #endif
        #expect(RuntimeCrossReferences.isAvailable == linksTheAnalysis)
        #expect(RuntimeCrossReferences.isAvailable == traitIsOn)
    }

    @Test(
        "Without the analysis, install() puts no command on a connection",
        .enabled(if: !RuntimeCrossReferences.isAvailable, "a build with the analysis installs every command")
    )
    func installRegistersNoCommandWithoutTheTrait() {
        RuntimeCrossReferences.install()

        #expect(InstalledCrossReferenceCommands.installedNames().isEmpty)
    }

    @Test(
        "Without the analysis, every client method throws unavailableInThisBuild before dispatching",
        .enabled(if: !RuntimeCrossReferences.isAvailable, "a build with the analysis dispatches")
    )
    func clientMethodsThrowUnavailableInThisBuildWithoutDispatching() async throws {
        // A client engine with no connection: whatever it dispatches fails
        // with the engine's own error, never with the cross-reference one —
        // so a client method that throws `unavailableInThisBuild` here has
        // not dispatched. Over XPC a dispatched command no process installed
        // would never be answered at all.
        let engine = RuntimeEngine(source: .remote(name: "peer", identifier: "com.example.cross-references-unavailable", role: .client))
        do {
            _ = try await engine.dispatch(RuntimeCrossReferences.PreparedByteCountCommand())
            Issue.record("a client engine without a connection answered a dispatched command")
        } catch {
            #expect(!(error is RuntimeCrossReferenceError), "dispatching failed with \(error), which the client methods' own error cannot be told from")
        }

        try await Self.expectEveryClientMethodThrowsUnavailable(on: engine)
    }

    @Test(
        "Without the analysis, an engine reading a file throws unavailableInThisBuild too, not unknownCommand",
        .enabled(if: !RuntimeCrossReferences.isAvailable, "a build with the analysis answers a file's engine with unknownCommand")
    )
    func fileEnginesThrowUnavailableInThisBuildWithoutTheTrait() async throws {
        let engine = RuntimeEngine(source: .file(name: "true", url: URL(fileURLWithPath: "/usr/bin/true")))

        try await Self.expectEveryClientMethodThrowsUnavailable(on: engine)
    }

    @Test("The models, the commands and the client methods import nothing of swift-disassembler; everything under Analysis/ compiles only with the trait")
    func modelsCompileWithoutCrossReferenceAnalysis() throws {
        let privateModules: Set<String> = ["CrossReferenceAnalysis", "AnnotatedDisassembly"]
        let sourceFiles = try Self.moduleSourceFiles()
        #expect(sourceFiles.contains { $0.pathComponents.contains("Models") }, "found no source under \(Self.moduleSourceDirectory.path)")

        for file in sourceFiles {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
            let relativePath = file.path.replacingOccurrences(of: Self.moduleSourceDirectory.path + "/", with: "")
            if file.deletingLastPathComponent().lastPathComponent == "Analysis" {
                let firstCodeLine = lines.first { line in
                    let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                    return !trimmedLine.isEmpty && !trimmedLine.hasPrefix("//")
                }
                #expect(firstCodeLine == "#if SwiftDisassembler", "\(relativePath) is compiled without the trait")
            } else {
                let importedPrivateModules = lines.compactMap(Self.importedModule(in:)).filter(privateModules.contains)
                #expect(importedPrivateModules.isEmpty, "\(relativePath) imports \(importedPrivateModules) outside Analysis/")
            }
        }
    }

    private static func expectEveryClientMethodThrowsUnavailable(on engine: RuntimeEngine) async throws {
        let imagePath = "/usr/lib/libobjc.A.dylib"
        let object = RuntimeObject(name: "NSObject", displayName: "NSObject", kind: .objc(.type(.class)), imagePath: imagePath, children: [])
        let unavailable = RuntimeCrossReferenceError.unavailableInThisBuild

        await #expect(throws: unavailable) { _ = try await engine.callees(of: .selector("init")) }
        await #expect(throws: unavailable) { _ = try await engine.callers(of: .selector("init")) }
        await #expect(throws: unavailable) { _ = try await engine.typeReferences(to: object) }
        await #expect(throws: unavailable) {
            _ = try await engine.prepareCrossReferences(forImageAt: imagePath, options: RuntimeCrossReferencePreparationOptions(residentByteLimit: 0))
        }
        await #expect(throws: unavailable) { try await engine.setPreparedCrossReferenceByteLimit(0) }
        await #expect(throws: unavailable) { _ = try await engine.symbolicate([0x1000], inImageAt: imagePath) }
        await #expect(throws: unavailable) { _ = try await engine.locations(ofSymbolNamed: "_objc_release") }
        await #expect(throws: unavailable) { _ = try await engine.preparedCrossReferenceByteCount() }
        await #expect(throws: unavailable) { _ = try await engine.functions(inImageAt: imagePath) }
        await #expect(throws: unavailable) { _ = try await engine.disassembly(of: .name("_objc_release"), inImageAt: imagePath) }
    }

    /// `Sources/RuntimeViewerCrossReferences`, found from this file.
    private static var moduleSourceDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/RuntimeViewerCrossReferences")
            .standardizedFileURL
    }

    private static func moduleSourceFiles() throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: moduleSourceDirectory, includingPropertiesForKeys: nil) else { return [] }
        return enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
            .map(\.standardizedFileURL)
    }

    /// The module an `import` line names (`import CrossReferenceAnalysis`,
    /// `public import AnnotatedDisassembly`, `@testable import X.Y`); `nil`
    /// for any other line.
    private static func importedModule(in line: String) -> String? {
        let words = line.trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard let importIndex = words.firstIndex(of: "import"), importIndex + 1 < words.count else { return nil }
        let wordsBeforeImport = words[..<importIndex]
        let modifiers: Set<Substring> = ["public", "package", "internal", "fileprivate", "private"]
        guard wordsBeforeImport.allSatisfy({ $0.hasPrefix("@") || modifiers.contains($0) }) else { return nil }
        var moduleIndex = importIndex + 1
        let importKinds: Set<Substring> = ["struct", "class", "enum", "protocol", "typealias", "func", "var", "let"]
        if importKinds.contains(words[moduleIndex]), moduleIndex + 1 < words.count {
            moduleIndex += 1
        }
        return words[moduleIndex].split(separator: ".").first.map(String.init)
    }
}
