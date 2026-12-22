import Foundation
import MachOKit
import Testing
@testable import RuntimeViewerCore

private let archivedCacheURL = URL(fileURLWithPath: "/Volumes/DyldSharedCaches/iOS/26.0/dyld_shared_cache_arm64e")

/// An iOS device's dyld shared cache opened as a file: its images list their
/// local symbols as `<redacted>`, and the `.symbols` file beside it has the
/// names (MachOKitExtensions proposal `device-cache-local-symbols`).
@Suite(
    "Device cache file mode",
    .enabled(if: FileManager.default.fileExists(atPath: archivedCacheURL.path + ".symbols"), "needs the archived iOS 26.0 cache")
)
struct DeviceCacheFileModeTests {
    private static let quartzCorePath = "/System/Library/Frameworks/QuartzCore.framework/QuartzCore"

    @Test("An iOS cache's C++ objects include classes the image does not export")
    func cPlusPlusObjectsOfAnIOSImage() async throws {
        let file = try RuntimeFile(contentsOf: archivedCacheURL)
        let engine = try RuntimeEngine(reading: file, engineID: "DeviceCacheFileModeTests")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let objects = try await engine.objects(in: Self.quartzCorePath, includesCPlusPlusObjects: true)
        let renderNamespace = try #require(objects.first { $0.displayName == "CA" }?.children.first { $0.displayName.hasSuffix("Render") })
        let updater = try #require(renderNamespace.children.first { $0.displayName.hasSuffix("Updater") })
        let interface = try #require(await engine.interface(for: updater, options: .init()))
        #expect(interface.interfaceString.string.contains("prepare_sublayer0"))
    }

    @Test("Its derived data is kept apart from a copy's without the .symbols file")
    func derivedDataIdentity() throws {
        let copyDirectoryURL = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceCacheFileModeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: copyDirectoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copyDirectoryURL) }
        // The main file alone, copied: opening a file resolves links, and the
        // header is all an identity is read from.
        let copyURL = copyDirectoryURL.appendingPathComponent(archivedCacheURL.lastPathComponent)
        try FileManager.default.copyItem(at: archivedCacheURL, to: copyURL)

        func directoryName(ofCacheAt url: URL) throws -> String {
            try #require(RuntimeDerivedData.systemIdentity(forCacheImagesOf: RuntimeFile(contentsOf: url))).directoryName
        }
        let completeName = try directoryName(ofCacheAt: archivedCacheURL)
        let copyName = try directoryName(ofCacheAt: copyURL)
        #expect(completeName == copyName + "-Symbols")
    }
}
