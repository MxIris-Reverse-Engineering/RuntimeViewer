import Testing
@testable import RuntimeViewerCore

/// The rules of the tables a jump finds a name's defining image through. What they mean for real
/// images: `CrossImageTypeLookupAfterIndexRemovalTests`.
@Suite("Defining image table")
struct RuntimeDefiningImageTableTests {
    private struct Definition: Equatable {
        let imagePath: String
        let note: String
    }

    private static func table(_ registrations: [(name: String, imagePath: String)]) -> RuntimeDefiningImageTable<Definition> {
        var table = RuntimeDefiningImageTable<Definition>(imagePath: { $0.imagePath })
        for registration in registrations {
            table.register(Definition(imagePath: registration.imagePath, note: "first"), for: registration.name)
        }
        return table
    }

    @Test("the image that registers a name first stands for it")
    func firstImageStandsForTheName() {
        let table = Self.table([("Matrix", "/a"), ("Matrix", "/b"), ("Vector", "/b")])

        #expect(table["Matrix"]?.imagePath == "/a")
        #expect(table["Vector"]?.imagePath == "/b")
        #expect(table["Missing"] == nil)
    }

    @Test("the images that registered a name take over in the order they registered it")
    func laterImagesTakeOverInOrder() {
        var table = Self.table([("Matrix", "/a"), ("Matrix", "/b"), ("Matrix", "/c")])

        table.removeEntries(ofImageAt: "/a")
        #expect(table["Matrix"]?.imagePath == "/b")
        table.removeEntries(ofImageAt: "/b")
        #expect(table["Matrix"]?.imagePath == "/c")
        table.removeEntries(ofImageAt: "/c")
        #expect(table["Matrix"] == nil)
    }

    @Test("an image that goes while another stands for the name never takes over")
    func removedLaterImageNeverTakesOver() {
        var table = Self.table([("Matrix", "/a"), ("Matrix", "/b"), ("Matrix", "/c")])

        table.removeEntries(ofImageAt: "/b")
        table.removeEntries(ofImageAt: "/a")

        #expect(table["Matrix"]?.imagePath == "/c")
    }

    @Test("an image registering a name again changes nothing, whether it stands for the name or not")
    func registeringAgainChangesNothing() {
        var table = Self.table([("Matrix", "/a"), ("Matrix", "/b")])
        table.register(Definition(imagePath: "/a", note: "second"), for: "Matrix")
        table.register(Definition(imagePath: "/b", note: "second"), for: "Matrix")

        #expect(table["Matrix"] == Definition(imagePath: "/a", note: "first"))
        table.removeEntries(ofImageAt: "/a")
        #expect(table["Matrix"] == Definition(imagePath: "/b", note: "first"))
        table.removeEntries(ofImageAt: "/b")
        #expect(table["Matrix"] == nil)
    }

    @Test("removing everything leaves no image to take over")
    func removeAllLeavesNothing() {
        var table = Self.table([("Matrix", "/a"), ("Matrix", "/b")])

        table.removeAll()
        #expect(table["Matrix"] == nil)
        table.register(Definition(imagePath: "/c", note: "first"), for: "Matrix")
        table.removeEntries(ofImageAt: "/c")
        #expect(table["Matrix"] == nil)
    }
}
