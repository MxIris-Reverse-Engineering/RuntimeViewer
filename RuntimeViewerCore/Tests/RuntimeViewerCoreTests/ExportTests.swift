import Testing
import Foundation
@testable import RuntimeViewerCore

@Suite("RuntimeInterfaceExportConfiguration")
struct RuntimeInterfaceExportConfigurationTests {
    @Test("Format raw values")
    func formatRawValues() {
        #expect(RuntimeInterfaceExportConfiguration.Format.singleFile.rawValue == 0)
        #expect(RuntimeInterfaceExportConfiguration.Format.directory.rawValue == 1)
    }

    @Test("init sets all properties")
    func initSetsAllProperties() {
        let directory = URL(fileURLWithPath: "/tmp/export")
        let config = RuntimeInterfaceExportConfiguration(
            imagePath: "/usr/lib/libobjc.A.dylib",
            imageName: "libobjc.A",
            directory: directory,
            objcFormat: .singleFile,
            swiftFormat: .directory,
            generationOptions: .mcp
        )
        #expect(config.imagePath == "/usr/lib/libobjc.A.dylib")
        #expect(config.imageName == "libobjc.A")
        #expect(config.directory == directory)
        #expect(config.objcFormat == .singleFile)
        #expect(config.swiftFormat == .directory)
        #expect(config.includeMetadata == true)
    }

    @Test("init can disable metadata output")
    func initCanDisableMetadataOutput() {
        let config = RuntimeInterfaceExportConfiguration(
            imagePath: "/usr/lib/libobjc.A.dylib",
            imageName: "libobjc.A",
            directory: URL(fileURLWithPath: "/tmp/export"),
            objcFormat: .singleFile,
            swiftFormat: .directory,
            generationOptions: .mcp,
            includeMetadata: false
        )
        #expect(config.includeMetadata == false)
    }
}

@Suite("RuntimeInterfaceExportResult")
struct RuntimeInterfaceExportResultTests {
    @Test("init sets all properties")
    func initSetsAllProperties() {
        let result = RuntimeInterfaceExportResult(
            succeeded: 100,
            failed: 5,
            totalDuration: 12.5,
            objcCount: 60,
            swiftCount: 40
        )
        #expect(result.succeeded == 100)
        #expect(result.failed == 5)
        #expect(result.totalDuration == 12.5)
        #expect(result.objcCount == 60)
        #expect(result.swiftCount == 40)
    }

    @Test("zero counts")
    func zeroCounts() {
        let result = RuntimeInterfaceExportResult(
            succeeded: 0,
            failed: 0,
            totalDuration: 0,
            objcCount: 0,
            swiftCount: 0
        )
        #expect(result.succeeded == 0)
        #expect(result.failed == 0)
    }
}

@Suite("RuntimeInterfaceExportEvent.Phase")
struct RuntimeInterfaceExportPhaseTests {
    @Test("all phases can be created")
    func allPhases() {
        let phases: [RuntimeInterfaceExportEvent.Phase] = [.preparing, .exporting, .writing]
        #expect(phases.count == 3)
    }
}

@Suite("RuntimeInterfaceExportReporter")
struct RuntimeInterfaceExportReporterTests {
    @Test("can be initialized")
    func init_() {
        let reporter = RuntimeInterfaceExportReporter()
        #expect(reporter.events is AsyncStream<RuntimeInterfaceExportEvent>)
    }
}

@Suite("RuntimeInterfaceExportMetadata")
struct RuntimeInterfaceExportMetadataTests {
    @Test("README includes RuntimeViewer, module, date, options, and license metadata")
    func readmeIncludesExportMetadata() {
        let metadata = makeMetadata()
        let readme = metadata.makeREADME()

        #expect(readme.contains("RuntimeViewer 2.0.1 (build 20260510.12.00, commit abc123def456)"))
        #expect(readme.contains("- Path: /usr/lib/libExample.dylib"))
        #expect(readme.contains("- Mach-O current version: 1.2.3"))
        #expect(readme.contains("- Generated at: 1970-01-01T00:00:00.000Z"))
        #expect(readme.contains("## Dump Options"))
        #expect(readme.contains("- Add ivar offset comments: Enabled - Adds ivar memory offset comments"))
        #expect(readme.contains("- Print member addresses: Enabled - Adds member address comments"))
        #expect(readme.contains("- Member sort order: By category - Controls how members are ordered"))
        #expect(readme.contains("- C Type Replacement: Disabled; replacements: none - Rewrites matching C primitive type spellings"))
        #expect(readme.contains("- RuntimeViewer license: MIT License"))
    }

    /// An export with Break Long Types on writes the long types over several lines; the README
    /// says so, with the width (evolution proposal `multiline-type-formatting`).
    @Test("the dump options describe Break Long Types with its width")
    func exportMetadataDescribesBreakLongTypes() throws {
        var options = RuntimeObjectInterface.GenerationOptions()
        let offOption = try #require(RuntimeInterfaceExportMetadata.DumpOptionsInfo.describe(options, includesCPlusPlusObjects: false).swiftInterfaceOptions.first { $0.name == "Break long types" })
        #expect(offOption.value == "Disabled")

        options.swiftInterfaceOptions.breaksLongTypes = true
        options.swiftInterfaceOptions.maximumLineWidth = 120
        let onOption = try #require(RuntimeInterfaceExportMetadata.DumpOptionsInfo.describe(options, includesCPlusPlusObjects: false).swiftInterfaceOptions.first { $0.name == "Break long types" })
        #expect(onOption.value == "Enabled")
        #expect(onOption.description.contains("120 columns"))
    }

    @Test("make uses engine-provided module metadata")
    func makeUsesEngineProvidedModuleMetadata() {
        let configuration = RuntimeInterfaceExportConfiguration(
            imagePath: "/remote/System/Library/Frameworks/SwiftUICore.framework/SwiftUICore",
            imageName: "SwiftUICore",
            directory: FileManager.default.temporaryDirectory,
            objcFormat: .singleFile,
            swiftFormat: .singleFile,
            generationOptions: .mcp
        )
        let module = RuntimeInterfaceExportMetadata.ModuleInfo(
            name: "SwiftUICore",
            path: "/remote/System/Library/Frameworks/SwiftUICore.framework/SwiftUICore",
            resolvedPath: nil,
            bundleIdentifier: "com.apple.SwiftUICore",
            bundleShortVersion: "8.0.66.1.103",
            bundleVersion: "8.0.66.1.103",
            installName: "/System/Library/Frameworks/SwiftUICore.framework/SwiftUICore",
            currentVersion: "8.0.66",
            compatibilityVersion: "1.0.0",
            sourceVersion: "1165.1.103",
            uuid: "A8FC6D2D-DFE9-3557-A734-7F2B231F8C97"
        )

        let metadata = RuntimeInterfaceExportMetadata.make(
            configuration: configuration,
            module: module,
            objcInterfaceCount: 1,
            swiftInterfaceCount: 2,
            succeeded: 3,
            failed: 0,
            generatedAt: Date(timeIntervalSince1970: 0)
        )

        #expect(metadata.module.installName == "/System/Library/Frameworks/SwiftUICore.framework/SwiftUICore")
        #expect(metadata.module.currentVersion == "8.0.66")
        #expect(metadata.module.sourceVersion == "1165.1.103")
    }

    @Test("writer emits README only")
    func writerEmitsReadmeOnly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeViewerExportMetadataTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let metadata = makeMetadata()
        try RuntimeInterfaceExportWriter.writeMetadata(metadata, to: directory)

        let readmeURL = directory.appendingPathComponent("README.md")
        #expect(FileManager.default.fileExists(atPath: readmeURL.path))
        #expect(!FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("RuntimeViewerExportInfo.plist").path
        ))
    }

    private func makeMetadata() -> RuntimeInterfaceExportMetadata {
        RuntimeInterfaceExportMetadata(
            runtimeViewer: .init(
                name: "RuntimeViewer",
                bundleIdentifier: "dev.mxiris.runtimeviewer",
                version: "2.0.1",
                build: "20260510.12.00",
                gitCommit: "abc123def456",
                gitBranch: "feature/export",
                buildDate: "2026-05-10T12:00:00Z"
            ),
            module: .init(
                name: "libExample",
                path: "/usr/lib/libExample.dylib",
                resolvedPath: nil,
                bundleIdentifier: nil,
                bundleShortVersion: nil,
                bundleVersion: nil,
                installName: "/usr/lib/libExample.dylib",
                currentVersion: "1.2.3",
                compatibilityVersion: "1.0.0",
                sourceVersion: "100.2.3",
                uuid: "4D7909F9-8B04-4C14-8830-CA7BC22FE130"
            ),
            export: .init(
                generatedAt: Date(timeIntervalSince1970: 0),
                objcFormat: "Single file",
                swiftFormat: "Directory",
                objcInterfaceCount: 4,
                swiftInterfaceCount: 6,
                succeeded: 10,
                failed: 1,
                dumpOptions: .describe(.mcp, includesCPlusPlusObjects: false)
            ),
            license: .init(
                runtimeViewerLicense: "MIT License",
                notice: "Generated interfaces are derived from the selected module."
            )
        )
    }
}

/// Objects whose interfaces would land in one file (CA.42 of the 2026-12-04 codebase audit):
/// the directory format names a file after an object's display name, which leaves out a Swift
/// private type's discriminator, and a destination on APFS does not tell names apart by case.
@Suite("RuntimeInterfaceExportWriter file names")
struct RuntimeInterfaceExportWriterFileNameTests {
    private static func item(fileName: String, text: String) -> RuntimeInterfaceExportItem {
        RuntimeInterfaceExportItem(
            object: RuntimeObject(name: text, displayName: text, kind: .objc(.type(.class)), imagePath: "/usr/lib/libExample.dylib", children: []),
            plainText: text,
            suggestedFileName: fileName
        )
    }

    @Test("objects that would share a file name each get a file of their own")
    func objectsSharingAFileName() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeInterfaceExportWriterFileNameTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let items = [
            Self.item(fileName: "Layout.h", text: "the first Layout"),
            Self.item(fileName: "Layout.h", text: "the second Layout"),
            Self.item(fileName: "Layout-2.h", text: "a class named Layout-2"),
            Self.item(fileName: "Foo.h", text: "Foo"),
            Self.item(fileName: "foo.h", text: "foo"),
        ]

        let result = try RuntimeInterfaceExportWriter.write(items, as: .objectiveC, format: .directory, to: directory, imageName: "libExample")

        let groupDirectory = directory.appendingPathComponent(RuntimeInterfaceExportItem.Group.objectiveC.directoryName)
        let fileNames = try FileManager.default.contentsOfDirectory(atPath: groupDirectory.path)
        let writtenTexts = try Set(fileNames.map { try String(contentsOf: groupDirectory.appendingPathComponent($0), encoding: .utf8) })
        #expect(result.writtenCount == items.count)
        #expect(result.failedItems.isEmpty)
        #expect(writtenTexts == Set(items.map(\.plainText)), "every interface is on disk, none written over another")
        #expect(fileNames.contains("Layout.h"), "the first object keeps its name")
        #expect(fileNames.contains("Layout-2.h"), "an object no other shares a name with keeps its name")
    }
}

/// An export whose files cannot be written (CA.43 of the 2026-12-04 codebase audit): it used to
/// report a failed writing phase and then every printed interface as succeeded, with nothing on disk.
@Suite("Export write failures")
struct RuntimeInterfaceExportWriteFailureTests {
    @Test("an export whose files cannot be written counts none of its interfaces as succeeded")
    func unwritableDestinationCountsNothingSucceeded() async throws {
        let engine = RuntimeEngine(source: .local, engineID: "RuntimeInterfaceExportWriteFailureTests")
        try await engine.connect()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RuntimeInterfaceExportWriteFailureTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let configuration = RuntimeInterfaceExportConfiguration(
            imagePath: "/usr/lib/libobjc.A.dylib",
            imageName: "libobjc",
            directory: directory,
            objcFormat: .singleFile,
            swiftFormat: .singleFile,
            generationOptions: try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: Data("{}".utf8)),
            includeMetadata: false
        )

        let reporter = RuntimeInterfaceExportReporter()
        async let exporting: Void = engine.exportInterfaces(with: configuration, reporter: reporter)
        var completedResult: RuntimeInterfaceExportResult?
        var failedPhases: [RuntimeInterfaceExportEvent.Phase] = []
        for await event in reporter.events {
            switch event {
            case .completed(let result):
                completedResult = result
            case .phaseFailed(let phase, _):
                failedPhases.append(phase)
            default:
                break
            }
        }
        try await exporting

        let result = try #require(completedResult)
        #expect(result.succeeded == 0, "nothing was written, yet \(result.succeeded) interfaces were reported succeeded")
        #expect(result.failed > 0)
        #expect(result.objcCount == 0)
        #expect(failedPhases == [.writing], "the writing phase still reports its failure")
    }
}
