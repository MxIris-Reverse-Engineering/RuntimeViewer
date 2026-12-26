import Foundation
import Testing
@testable import RuntimeViewerCore

/// The two faces of a type, asked of an image read as a file and of the same
/// image loaded in this process.
///
/// Which Swift type an Objective-C one is comes from the image's relationship
/// table, which is read from the file as it is from memory. So a file engine
/// marks, lists and jumps between the same types as the in-process one, and
/// everything built on that is checked here with both: the sidebar's marks, the
/// jump (`RuntimeEngine.counterpart(for:)`), the rows of the relationship
/// queries and the objects a Find corpus is made of.
/// `RuntimeObjectCounterpartTests` covers the jump itself in more detail, in
/// process.
///
/// Uses the engines of `RelationshipBaselineTests`, with the same five images
/// indexed by each reader.
@Suite("Counterparts with either reader", .serialized)
struct RuntimeObjectCounterpartReaderTests {
    typealias Reader = RelationshipBaselineTests.Reader
    typealias Image = RelationshipBaselineTests.Image

    /// A type as either reader names it.
    private struct Identity: Hashable, CustomStringConvertible {
        let kind: RuntimeObjectKind
        let name: String
        let imagePath: String

        init(_ object: RuntimeObject) {
            self.kind = object.kind
            self.name = object.name
            self.imagePath = object.imagePath
        }

        var description: String { "\(kind) \(name) in \((imagePath as NSString).lastPathComponent)" }
    }

    @Test("both readers mark the same Swift types as Objective-C ones", arguments: Image.allCases)
    func readersMarkTheSameTypes(image: Image) async throws {
        func markedTypes(_ reader: Reader) async throws -> Set<Identity> {
            Set(try await Self.objects(of: image, with: reader).filter { !$0.properties.isDisjoint(with: [.isObjCClass, .isObjCProtocol]) }.map(Identity.init))
        }

        let processTypes = try await markedTypes(.process)
        let fileTypes = try await markedTypes(.file)

        // libobjc is the one image without Swift.
        #expect(processTypes.isEmpty == (image == .libobjc))
        #expect(fileTypes == processTypes, "\(Self.difference(fileTypes, processTypes))")
    }

    /// Every kind of pair at once: a Swift class, an `@objc @implementation`
    /// extension and an `@objc` protocol with the Objective-C type each one is,
    /// from both ends.
    @Test("both readers jump between the same faces, and back", arguments: Image.allCases)
    func readersJumpBetweenTheSameFaces(image: Image) async throws {
        func faces(_ reader: Reader) async throws -> [Identity: Identity?] {
            let engine = try await reader.sharedEngine()
            var faces: [Identity: Identity?] = [:]
            for object in try await Self.objects(of: image, with: reader) where object.counterpartKind != nil {
                let counterpart = try await engine.counterpart(for: object)
                faces.updateValue(counterpart.map(Identity.init), forKey: Identity(object))
                // A copy of another image's protocol leads to the Swift face
                // there, which leads back to that image's own record.
                if let counterpart, counterpart.imagePath == object.imagePath {
                    #expect(try await engine.counterpart(for: counterpart) == object, "\(Identity(object)) with the \(reader.rawValue) reader")
                }
            }
            return faces
        }

        let processFaces = try await faces(.process)
        let fileFaces = try await faces(.file)

        #expect(processFaces.isEmpty == (image == .libobjc))
        #expect(Set(fileFaces.keys) == Set(processFaces.keys), "\(Self.difference(Set(fileFaces.keys), Set(processFaces.keys)))")
        let disagreements = processFaces.filter { type, face in fileFaces[type] != face }
        #expect(disagreements.isEmpty, "\(disagreements.count) of \(processFaces.count), such as \(disagreements.prefix(5))")
    }

    /// SwiftUICore declares the protocol in Swift, and SwiftUI holds a copy of
    /// its record: the jump leaves the image it starts in.
    @Test("a copy of another image's @objc protocol jumps to where it is declared", arguments: Reader.allCases)
    func protocolCopyJumpsToItsDeclaration(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let declaration = try #require(try await Self.objects(of: .swiftUICore, with: reader).first {
            $0.kind == .swift(.type(.protocol)) && $0.displayName == "SwiftUI.PlatformAccessibilityElementProtocol"
        })
        let record = try #require(try await engine.counterpart(for: declaration))
        let copy = try #require(try await Self.objects(of: .swiftUI, with: reader).first { $0.kind == record.kind && $0.name == record.name })

        #expect(try await engine.counterpart(for: copy) == declaration)
    }

    /// The rows are built apart from the sidebar's entries, from the type's
    /// name.
    @Test("a relationship row carries the mark of the sidebar's entry", arguments: Reader.allCases)
    func relationshipRowsCarryTheMark(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let view = try #require(try await Self.objects(of: .appKit, with: reader).first { $0.kind == .objc(.type(.class)) && $0.name == "NSView" })
        let marks: RuntimeObject.Properties = [.isObjCClass, .isObjCProtocol]
        var listedMarks: [Identity: RuntimeObject.Properties] = [:]
        for image in Image.allCases {
            for object in try await Self.objects(of: image, with: reader) {
                listedMarks[Identity(object)] = object.properties.intersection(marks)
            }
        }

        let swiftRows = try await engine.relationships(for: view).subclasses.filter { $0.kind == .swift(.type(.class)) }

        // One of each: a class with a class object carries the mark, and a
        // generic one, which has none, does not.
        #expect(swiftRows.first { $0.displayName == "AppKit.NSScrollPocket" }?.properties.contains(.isObjCClass) == true)
        #expect(swiftRows.first { $0.displayName.hasPrefix("SwiftUI.NSHostingView") }?.properties.contains(.isObjCClass) == false)
        let differingRows = swiftRows.filter { $0.properties.intersection(marks) != listedMarks[Identity($0)] }
        #expect(differingRows.isEmpty, "\(differingRows.map(\.displayName))")
    }

    /// Find shows the objects of the corpus with the icons and menus of the
    /// sidebar, which read the marks.
    @Test("a Find corpus holds the marked objects", arguments: Reader.allCases)
    func corpusObjectsCarryTheMark(reader: Reader) async throws {
        let engine = try await reader.sharedEngine()
        let corpusObjects = try await engine.corpusPrinting(forImageAt: Image.appKit.path).objects()

        let scrollPocket = try #require(corpusObjects.first { $0.kind == .swift(.type(.class)) && $0.displayName == "AppKit.NSScrollPocket" })
        #expect(scrollPocket.properties.contains(.isObjCClass))
        #expect(scrollPocket.counterpartKind == .objcClass)
    }

    // MARK: - Helpers

    /// The objects the sidebar lists for `image`, nested ones included.
    private static func objects(of image: Image, with reader: Reader) async throws -> [RuntimeObject] {
        func flattened(_ objects: [RuntimeObject]) -> [RuntimeObject] { objects.flatMap { [$0] + flattened($0.children) } }
        return flattened(try await reader.sharedEngine().objects(in: image.path))
    }

    private static func difference(_ fileTypes: Set<Identity>, _ processTypes: Set<Identity>) -> String {
        func summary(_ types: Set<Identity>) -> String { "\(types.count), such as \(types.map(\.description).sorted().prefix(5))" }
        return "only from the file: \(summary(fileTypes.subtracting(processTypes))); only in process: \(summary(processTypes.subtracting(fileTypes)))"
    }
}
