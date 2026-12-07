#if os(macOS)

import Foundation
import Testing
@testable import RuntimeViewerAppCore

/// A batch export writes each image into a directory of its own under the destination
/// (CA.41 of the 2026-12-04 codebase audit). Images are named by the last component of their
/// path, so two of them can share a name — the WebKit of macOS and the one under iOSSupport
/// on a Mac Catalyst engine, two dylibs of a folder — and a destination on APFS does not tell
/// names apart by case.
@Suite("Batch export directory names")
@MainActor
struct BatchExportingDirectoryNameTests {
    @Test("images that share a name each get a directory of their own")
    func imagesSharingANameGetDirectoriesOfTheirOwn() {
        let images = [
            BatchExportingImage(path: "/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit", name: "WebKit"),
            BatchExportingImage(path: "/System/iOSSupport/System/Library/Frameworks/WebKit.framework/Versions/A/WebKit", name: "WebKit"),
            BatchExportingImage(path: "/usr/lib/libobjc.A.dylib", name: "libobjc.A.dylib"),
        ]

        let directoryNames = BatchExportingProgressViewModel.perImageDirectoryNames(for: images)

        #expect(directoryNames.count == images.count)
        #expect(Set(directoryNames.map { $0.lowercased() }).count == images.count)
        #expect(directoryNames[0] == "WebKit", "the first image keeps its name")
        #expect(directoryNames[2] == "libobjc.A.dylib", "an image no other shares a name with keeps its name")
    }

    @Test("names that differ only in case get directories of their own")
    func namesDifferingOnlyInCaseGetDirectoriesOfTheirOwn() {
        let images = [
            BatchExportingImage(path: "/Folder/One/libFoo.dylib", name: "libFoo.dylib"),
            BatchExportingImage(path: "/Folder/Two/libfoo.dylib", name: "libfoo.dylib"),
        ]

        let directoryNames = BatchExportingProgressViewModel.perImageDirectoryNames(for: images)

        #expect(Set(directoryNames.map { $0.lowercased() }).count == images.count)
    }

    @Test("a name made unique never takes the name of another image")
    func uniqueNameNeverTakesAnotherImagesName() {
        let images = [
            BatchExportingImage(path: "/A/Foo", name: "Foo"),
            BatchExportingImage(path: "/B/Foo", name: "Foo"),
            BatchExportingImage(path: "/C/Foo-2", name: "Foo-2"),
        ]

        let directoryNames = BatchExportingProgressViewModel.perImageDirectoryNames(for: images)

        #expect(Set(directoryNames.map { $0.lowercased() }).count == images.count)
    }
}

#endif
