import Foundation
import ObjCDeclarationRendering
import ObjCIndexing
import Semantic

// The sections, their factories and the relationship resolvers are generic
// over the way an image is read (`RuntimeImageReading`). `RuntimeEngine` is
// not: it holds them through protocols that name only RuntimeViewer's own
// types — this one, `RuntimeSwiftSectioning`, `RuntimeObjCSectionProviding`,
// `RuntimeSwiftSectionProviding`, `RuntimeRelationshipsResolving` and
// `RuntimeTypeRelationshipsResolving`. Each factory protocol says what section
// it hands out as an associated type, so a call through `any` gets that section back
// erased to the section protocol, and the factories keep returning their
// concrete sections to the generic code around them.

/// What the engine asks an image's Objective-C section.
protocol RuntimeObjCSectioning: Actor {
    nonisolated var imagePath: String { get }

    /// The SDK platform the type index reads for this image, by its raw value
    /// (`RuntimeTypeNames.platformName(of:)`); `nil` for an image naming no
    /// platform an SDK covers.
    nonisolated var typeIndexPlatformName: String? { get }

    func allObjects() async throws -> [RuntimeObject]

    /// `swiftImportNotes` are what the image's Swift side shows a class's header to say about
    /// Swift imports (`RuntimeSwiftSectioning.objcSwiftImportNotes(for:)`); empty for anything else.
    func interface(for object: RuntimeObject, using options: ObjCGenerationOptions, transformer: Transformer.ObjCConfiguration, marksCommentStructure: Bool, swiftImportNotes: ObjCSwiftImportNotes) async throws -> RuntimeObjectInterface

    func memberAddresses(for object: RuntimeObject, memberName: String?) async throws -> [RuntimeMemberAddress]

    func makeRuntimeObject(forClassName className: String) -> RuntimeObject?

    func makeRuntimeObject(forProtocolName protocolName: String) -> RuntimeObject?

    func classHierarchy(for object: RuntimeObject) async throws -> [String]

    /// `swiftImportNotes` must be the ones `interface(for:using:transformer:marksCommentStructure:swiftImportNotes:)`
    /// is given for the object: Find highlights a result at its place in this print.
    /// `resolutionSession` is the corpus build's, shared by all its prints and
    /// released with the build; the print is the same without one.
    nonisolated func corpusPrint(for object: RuntimeObject, transformer: Transformer.Configuration, swiftImportNotes: ObjCSwiftImportNotes, resolutionSession: ObjCResolutionSession?) async throws -> RuntimeInterfaceCorpusPrint?

    /// Every struct and union of the image's type encodings — what the C list
    /// shows — with what the encodings say of each one's language, for the
    /// image's C++ section to claim (`CPlusPlusEncodedRecordClaim`).
    nonisolated func encodedRecords() -> [RuntimeObjCEncodedRecord]

    /// The fields of `record` as its C definition prints them between the
    /// braces, one a line, field names borrowed alike: a C++ class's data
    /// members. Waits for the engine's field name harvest first, as a struct's
    /// print does, so the two read alike. `nil` for a record the image does not
    /// have.
    func dataMembers(of record: RuntimeObjCEncodedRecord, using options: ObjCGenerationOptions, transformer: Transformer.ObjCConfiguration) async -> SemanticString?
}
