import Foundation
import FoundationToolbox
import MachOObjCSection
import ObjCDeclarationRendering
import ObjCDump
import ObjCTypeDecodeKit
import OrderedCollections
import Semantic
import SwiftInspection
import SwiftObjCInterop
import MetaCodable

/// `ObjCGenerationOptions`, the ObjC interface indexer and the whole
/// `ObjCDumpInfo → SemanticString` renderer now live library-side in
/// MachOObjCSection. This re-export keeps every existing
/// `ObjCGenerationOptions` reference in RuntimeViewer compiling unchanged.
@_exported import ObjCDeclarationRendering
@_exported import ObjCIndexing
import ObjCInterface

@Loggable(.private)
actor RuntimeObjCSection<Reading: RuntimeImageReading>: RuntimeObjCSectioning {
    typealias MachO = Reading.MachO
    enum Error: Swift.Error {
        case imageNotFound
        case invalidRuntimeObject
    }

    nonisolated let imagePath: String

    nonisolated let typeIndexPlatformName: String?

    private let machO: MachO

    /// Internal, not private: the corpus print in `RuntimeObjCSection+Corpus.swift`
    /// asks it for the engine's field name harvest too.
    nonisolated let factory: RuntimeObjCSectionFactory<Reading>

    /// Per-image Objective-C interface index: the parsed data store for this
    /// image (classes, protocols, categories, C struct/union definitions) plus
    /// the relationship table built alongside it.
    /// Constructed in `init` and populated by `objcIndexer.prepare()`;
    /// afterwards this section only *reads* it back to translate into
    /// `RuntimeViewerCore` domain types (`RuntimeObject`,
    /// `RuntimeObjectInterface`, `RuntimeMemberAddress`).
    ///
    /// The index keeps records, not members: listing objects, the class
    /// hierarchy and the relationships read the records, while an interface,
    /// a corpus print and the member addresses parse the object when they
    /// are asked for, reading the image as it is at that moment.
    ///
    /// `nonisolated let` so the factory can file its relationship table without
    /// an actor hop — `RuntimeObjCInterfaceIndexer` is `Sendable`.
    nonisolated let objcIndexer: RuntimeObjCInterfaceIndexer<Reading>

    /// Bare names of the classes this image implements through SE-0436's
    /// `@objc @implementation extension`. Such a class is a PURE Objective-C
    /// class — `objcIndexer` sees it and `isSwiftStable` is false for it — so
    /// nothing in the ObjC metadata alone tells it apart from a clang class.
    /// MachOSwiftSection joins the ObjC classlist with the image's Swift
    /// symbols to recognize it; both of this section's `RuntimeObject`
    /// factories read the answer from here so the sidebar and the Inspector's
    /// relationship rows agree.
    ///
    /// Lazy because the join costs a pass over the classlist: an image whose
    /// objects are never listed never pays for it. Both evidence tiers count,
    /// the inferred one included — a stripped image is exactly where this is
    /// worth having, and the ivar type encodings it reads (`?` or empty) are
    /// shapes clang never writes.
    private lazy var objcImplementationClassNames: Set<String> = Set(
        ObjCImplementationClasses.all(in: machO).map(\.className)
    )

    /// The resolution session this image's single prints share while they
    /// keep coming — an export's, one request per object — released once they
    /// stop. `interface(for:using:transformer:marksCommentStructure:swiftImportNotes:)`
    /// prints classes, protocols and categories through it; a corpus build
    /// brings its own session and never takes this one.
    nonisolated let idleResolutionSession: RuntimeObjCIdleResolutionSession

    /// `imagePath` is the key the factory caches the section under, which the
    /// image itself cannot be asked for: a file's `imagePath` is its install
    /// name, and dyld's spelling of a loaded image's can differ from the
    /// canonical one.
    ///
    /// `idleResolutionSession` is what a test replaces to choose how long the
    /// session outlives the last print.
    init(imagePath: String, machO: MachO, factory: RuntimeObjCSectionFactory<Reading>, idleResolutionSession: RuntimeObjCIdleResolutionSession = RuntimeObjCIdleResolutionSession(), progressContinuation: LoadingEventContinuation? = nil) async throws {
        #log(.info, "Initializing ObjC section for image: \(imagePath, privacy: .public)")
        self.machO = machO
        self.idleResolutionSession = idleResolutionSession
        self.typeIndexPlatformName = RuntimeTypeNames.platformName(of: machO)
        self.imagePath = imagePath
        self.factory = factory
        self.objcIndexer = RuntimeObjCInterfaceIndexer<Reading>(
            machO: machO,
            imagePath: imagePath,
            progressContinuation: progressContinuation
        )
        if Self.hasObjectiveCMetadataSections(in: machO) {
            try await objcIndexer.prepare()
        }
    }

    /// Whether `machO` contains any `__objc_*` section.
    ///
    /// Kernel images, kexts, and pure C/C++ binaries carry no Objective-C
    /// metadata. Skipping `objcIndexer.prepare()` avoids walking an empty
    /// export trie and avoids upstream `ObjCExportIndex` reading
    /// `SegmentCommand64.virtualMemoryAddress` as a signed `Int`, which traps
    /// on kernel-space 64-bit addresses (`0xFFFFFE00…`).
    private static func hasObjectiveCMetadataSections(in machO: MachO) -> Bool {
        machO.sections.contains { $0.sectionName.hasPrefix("__objc_") }
    }

    func allObjects() async throws -> [RuntimeObject] {
        #log(.debug, "Getting all ObjC objects")
        var results: [RuntimeObject] = []

        for structName in objcIndexer.structNames {
            results.append(.init(name: structName, displayName: structName, kind: .c(.struct), imagePath: imagePath, children: []))
        }

        for unionName in objcIndexer.unionNames {
            results.append(.init(name: unionName, displayName: unionName, kind: .c(.union), imagePath: imagePath, children: []))
        }

        for className in objcIndexer.classNames {
            let isSwiftStable = objcIndexer.classRecord(forName: className)?.isSwiftStable ?? false
            results.append(.init(
                name: className,
                displayName: className,
                kind: .objc(.type(.class)),
                imagePath: imagePath,
                children: [],
                properties: properties(forClassNamed: className, isSwiftStable: isSwiftStable)
            ))
        }

        for proto in objcIndexer.protocolNames {
            results.append(.init(
                name: proto,
                displayName: proto,
                kind: .objc(.type(.protocol)),
                imagePath: imagePath,
                children: [],
                properties: properties(forProtocolNamed: proto)
            ))
        }

        for category in objcIndexer.categoryNames {
            results.append(.init(name: category, displayName: category, kind: .objc(.category(.class)), imagePath: imagePath, children: []))
        }

        #log(.debug, "Found \(results.count, privacy: .public) ObjC objects")
        return results
    }

    /// The structs and unions `allObjects()` lists, in its order, each with
    /// the encodings' judgment of whether it is C++.
    nonisolated func encodedRecords() -> [RuntimeObjCEncodedRecord] {
        let indexer = objcIndexer.upstream
        let structs = indexer.structNames.map { structName in
            RuntimeObjCEncodedRecord(name: structName, kind: .struct, isCPlusPlusByEncoding: indexer.isCPlusPlusStruct(named: structName))
        }
        let unions = indexer.unionNames.map { unionName in
            RuntimeObjCEncodedRecord(name: unionName, kind: .union, isCPlusPlusByEncoding: indexer.isCPlusPlusUnion(named: unionName))
        }
        return structs + unions
    }

    func dataMembers(of record: RuntimeObjCEncodedRecord, using options: ObjCGenerationOptions, transformer: Transformer.ObjCConfiguration) async -> SemanticString? {
        let fieldNameIndex = await factory.fieldNameIndex()
        let builder = ObjCInterfaceBuilder(indexer: objcIndexer.upstream, machO: machO, fieldNameIndex: fieldNameIndex)
        let (cTypeReplacements, ivarOffsetCommentBuilder) = Self.builderInputs(for: transformer)
        switch record.kind {
        case .struct:
            return builder.structMembers(
                named: record.name,
                options: options,
                cTypeReplacements: cTypeReplacements,
                ivarOffsetCommentBuilder: ivarOffsetCommentBuilder
            )
        case .union:
            return builder.unionMembers(
                named: record.name,
                options: options,
                cTypeReplacements: cTypeReplacements,
                ivarOffsetCommentBuilder: ivarOffsetCommentBuilder
            )
        }
    }

    /// With `marksCommentStructure` on, the builder also marks what each
    /// comment is, and the interface carries the structure separated from
    /// the print; the text is the same either way.
    ///
    /// `swiftImportNotes` are what the image's Swift side shows a class's
    /// header to say about Swift imports — `NS_REFINED_FOR_SWIFT` on a member
    /// Swift knows by another name (`RuntimeSwiftSection.objcSwiftImportNotes(forClassNamed:)`).
    /// The engine supplies them; they apply to a class only.
    ///
    /// A class, protocol or category is printed with the image's idle
    /// resolution session (`idleResolutionSession`), so the prints of an
    /// export, which arrive one request at a time, parse each superclass and
    /// protocol once rather than once per object. The text is the same as
    /// without a session, except that prints within the idle duration of one
    /// another read a superclass as the first of them parsed it — see
    /// `RuntimeObjCIdleResolutionSession` for what the Swift runtime may have
    /// rewritten in between.
    func interface(for object: RuntimeObject, using options: ObjCGenerationOptions, transformer: Transformer.ObjCConfiguration, marksCommentStructure: Bool, swiftImportNotes: ObjCSwiftImportNotes = ObjCSwiftImportNotes()) async throws -> RuntimeObjectInterface {
        #log(.debug, "Generating interface for: \(object.name, privacy: .public)")
        let name = object.withImagePath(imagePath)

        // The strip switches, the C-type substitution and the rendering all
        // live in MachOObjCSection's `ObjCInterface`; this section only maps
        // RuntimeViewer's `Transformer` settings onto that API and wraps the
        // result back into a `RuntimeObjectInterface`.
        // `ObjCInterfaceBuilder` consumes the library's indexer, so it takes
        // `upstream` rather than the wrapper. Mirrors `RuntimeSwiftSection`
        // handing `indexer.upstream` to `GenericSpecializer`.
        //
        // A struct or union waits for the engine's field name harvest first,
        // so its first print already borrows the names its own image lacks;
        // a class, protocol or category never waits for it.
        let fieldNameIndex: ObjCFieldNameIndex
        switch name.kind {
        case .c(.struct), .c(.union):
            fieldNameIndex = await factory.fieldNameIndex()
        default:
            fieldNameIndex = ObjCFieldNameIndex()
        }
        let builder = ObjCInterfaceBuilder(indexer: objcIndexer.upstream, machO: machO, fieldNameIndex: fieldNameIndex, marksCommentStructure: marksCommentStructure)
        let (cTypeReplacements, ivarOffsetCommentBuilder) = Self.builderInputs(for: transformer)

        let interfaceString: SemanticString?
        switch name.kind {
        case .objc(.type(.class)):
            interfaceString = idleResolutionSession.withSession { session in
                builder.classInterface(
                    named: name.name,
                    options: options,
                    cTypeReplacements: cTypeReplacements,
                    ivarOffsetCommentBuilder: ivarOffsetCommentBuilder,
                    swiftImportNotes: swiftImportNotes,
                    session: session
                )
            }
        case .objc(.type(.protocol)):
            interfaceString = idleResolutionSession.withSession { session in
                builder.protocolInterface(
                    named: name.name,
                    options: options,
                    cTypeReplacements: cTypeReplacements,
                    ivarOffsetCommentBuilder: ivarOffsetCommentBuilder,
                    session: session
                )
            }
        case .objc(.category(.class)):
            interfaceString = idleResolutionSession.withSession { session in
                builder.categoryInterface(
                    uniqueName: name.name,
                    options: options,
                    cTypeReplacements: cTypeReplacements,
                    ivarOffsetCommentBuilder: ivarOffsetCommentBuilder,
                    session: session
                )
            }
        case .c(.struct):
            interfaceString = builder.structInterface(
                named: name.name,
                options: options,
                cTypeReplacements: cTypeReplacements,
                ivarOffsetCommentBuilder: ivarOffsetCommentBuilder
            )
        case .c(.union):
            interfaceString = builder.unionInterface(
                named: name.name,
                options: options,
                cTypeReplacements: cTypeReplacements,
                ivarOffsetCommentBuilder: ivarOffsetCommentBuilder
            )
        default:
            interfaceString = nil
        }

        if let interfaceString {
            if marksCommentStructure {
                return .init(object: name, markedInterfaceString: interfaceString.frozen(), interfaceLanguage: .objectiveC)
            }
            return .init(object: name, interfaceString: interfaceString, interfaceLanguage: .objectiveC)
        }

        #log(.default, "Invalid runtime object: \(object.name, privacy: .public) kind: \(String(describing: object.kind), privacy: .public)")
        throw Error.invalidRuntimeObject
    }

    /// The object's interface with everything any `ObjCGenerationOptions`
    /// could show, and what the switches decide marked with
    /// `VisibilityRegion`s — the Find corpus's form of it (see
    /// `corpusPrint(for:transformer:swiftImportNotes:resolutionSession:)`).
    /// Projected with some options, it reads as
    /// `interface(for:using:transformer:)` with them. C structs and unions
    /// have nothing to mark and print as usual. `nil` for an object this image
    /// does not have. `swiftImportNotes` must be the ones the display passes,
    /// or the projection would not read as what it shows.
    ///
    /// `resolutionSession` is the batch's, when the print is one of many: it
    /// keeps the superclasses and protocols parsed for the next print. The
    /// text is the same with or without one. Without one, the object is parsed
    /// whole now: a corpus print never takes the image's idle session
    /// (`idleResolutionSession`), which is for single prints.
    ///
    /// `fieldNameIndex` names the fields of a struct or union its image does
    /// not name: for one, the engine's harvest (`RuntimeObjCSectionFactory.fieldNameIndex()`),
    /// as `interface(for:using:transformer:marksCommentStructure:swiftImportNotes:)`
    /// prints it, or the two would not read alike; for anything else, an
    /// empty index. Required so that no caller prints a struct without
    /// deciding.
    nonisolated func markedInterface(for object: RuntimeObject, transformer: Transformer.ObjCConfiguration, swiftImportNotes: ObjCSwiftImportNotes = ObjCSwiftImportNotes(), resolutionSession: ObjCResolutionSession? = nil, fieldNameIndex: ObjCFieldNameIndex) -> SemanticString? {
        let name = object.withImagePath(imagePath)
        let builder = ObjCInterfaceBuilder(indexer: objcIndexer.upstream, machO: machO, fieldNameIndex: fieldNameIndex)
        let (cTypeReplacements, ivarOffsetCommentBuilder) = Self.builderInputs(for: transformer)
        switch name.kind {
        case .objc(.type(.class)):
            return builder.markedClassInterface(named: name.name, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder, swiftImportNotes: swiftImportNotes, session: resolutionSession)
        case .objc(.type(.protocol)):
            return builder.markedProtocolInterface(named: name.name, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder, session: resolutionSession)
        case .objc(.category(.class)):
            return builder.markedCategoryInterface(uniqueName: name.name, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder, session: resolutionSession)
        case .c(.struct):
            return builder.structInterface(named: name.name, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder)
        case .c(.union):
            return builder.unionInterface(named: name.name, cTypeReplacements: cTypeReplacements, ivarOffsetCommentBuilder: ivarOffsetCommentBuilder)
        default:
            return nil
        }
    }

    /// What `ObjCInterfaceBuilder` takes from RuntimeViewer's transformer
    /// settings: the C type spellings and the ivar offset comment. Internal so
    /// a test can print through the builder without any session.
    static func builderInputs(for transformer: Transformer.ObjCConfiguration) -> (cTypeReplacements: [ObjCPrimitiveTypePattern: String], ivarOffsetCommentBuilder: (@Sendable (Int) -> String)?) {
        let cTypeReplacements = transformer.cType.isEnabled
            ? transformer.cType.replacements.reduce(into: [ObjCPrimitiveTypePattern: String]()) { result, pair in
                guard let pattern = ObjCPrimitiveTypePattern(rawValue: pair.key.rawValue) else { return }
                result[pattern] = pair.value
            }
            : [:]
        let ivarOffsetCommentBuilder: (@Sendable (Int) -> String)?
        if transformer.ivarOffset.isEnabled {
            let module = transformer.ivarOffset
            ivarOffsetCommentBuilder = { offset in module.transform(.init(offset: offset)) }
        } else {
            ivarOffsetCommentBuilder = nil
        }
        return (cTypeReplacements, ivarOffsetCommentBuilder)
    }

    /// The object's own members that have an address, one row for each
    /// function behind them: a method's, then each property's getter and
    /// setter. The object is parsed now, as it is in the image at this moment.
    func memberAddresses(for object: RuntimeObject, memberName: String?) async throws -> [RuntimeMemberAddress] {
        #log(.debug, "Getting member addresses for: \(object.name, privacy: .public)")
        let members: [ObjCInterfaceMember]? = switch object.kind {
        case .objc(.type(.class)): objcIndexer.upstream.members(ofClassNamed: object.name)
        case .objc(.type(.protocol)): objcIndexer.upstream.members(ofProtocolNamed: object.name)
        case .objc(.category(.class)): objcIndexer.upstream.members(ofCategoryNamed: object.name)
        default: nil
        }
        let lowercasedMemberName = memberName?.lowercased()
        let result = (members ?? [])
            .filter { member in lowercasedMemberName.map(member.name.lowercased().contains) ?? true }
            .flatMap { member in
                member.implementations.map { implementation in
                    RuntimeMemberAddress(
                        name: member.name,
                        kind: member.runtimeMemberAddressKind(of: implementation),
                        symbolName: implementation.symbolName,
                        address: "0x" + String(implementation.address, radix: 16, uppercase: true)
                    )
                }
            }
        #log(.debug, "Found \(result.count, privacy: .public) ObjC member addresses")
        return result
    }

    /// Materialize an Objective-C class `RuntimeObject` for a known class
    /// name within this image. Mirrors the shape `allObjects()` emits
    /// (including `.isSwiftClass` for bridged classes), so relationship rows
    /// render identically to the sidebar's regular ObjC class entries.
    /// Returns `nil` when the class is not in this section.
    func makeRuntimeObject(forClassName className: String) -> RuntimeObject? {
        guard let classRecord = objcIndexer.classRecord(forName: className) else { return nil }
        return RuntimeObject(
            name: className,
            displayName: className,
            kind: .objc(.type(.class)),
            imagePath: imagePath,
            children: [],
            properties: properties(forClassNamed: className, isSwiftStable: classRecord.isSwiftStable)
        )
    }

    /// The two ways an ObjC class can turn out to be Swift underneath are
    /// mutually exclusive: a bridged Swift class has the Swift bit set in its
    /// class data pointer, an `@objc @implementation` one has it clear. So a
    /// class that is already `isSwiftStable` is never looked up in the
    /// `@implementation` index.
    ///
    /// `isNotExported` comes from MachOObjCSection's verdict on the class
    /// object, the same for a bridged Swift class, whose Swift face the Swift
    /// section marks from its own descriptor verdict.
    private func properties(forClassNamed className: String, isSwiftStable: Bool) -> RuntimeObject.Properties {
        var properties: RuntimeObject.Properties
        if isSwiftStable {
            properties = [.isSwiftClass]
        } else {
            properties = objcImplementationClassNames.contains(className) ? [.isObjCImplementation] : []
        }
        if objcIndexer.isClassDefinitelyNotExported(named: className) {
            properties.insert(.isNotExported)
        }
        return properties
    }

    /// Materialize an Objective-C protocol `RuntimeObject`. Used by the
    /// engine to surface the *target* of an ObjC-protocol-conformers query.
    /// Mirrors the shape `allObjects()` emits, `.isSwiftProtocol` included.
    func makeRuntimeObject(forProtocolName protocolName: String) -> RuntimeObject? {
        guard objcIndexer.protocolRecord(forName: protocolName) != nil else { return nil }
        return RuntimeObject(
            name: protocolName,
            displayName: protocolName,
            kind: .objc(.type(.protocol)),
            imagePath: imagePath,
            children: [],
            properties: properties(forProtocolNamed: protocolName)
        )
    }

    private func properties(forProtocolNamed protocolName: String) -> RuntimeObject.Properties {
        objcIndexer.upstream.isSwiftDefinedProtocol(named: protocolName) ? [.isSwiftProtocol] : []
    }
}

extension ObjCInterfaceMember {
    /// The kind of the row for `implementation`: `method`, `class method`,
    /// `property getter`, `class property setter`. `RuntimeMemberAddress.kind`
    /// is a string on the wire, and its readers tell members apart by it.
    fileprivate func runtimeMemberAddressKind(of implementation: Implementation) -> String {
        let kindName = switch implementation.role {
        case .method: "method"
        case .getter: "property getter"
        case .setter: "property setter"
        }
        return isClassMember ? "class " + kindName : kindName
    }
}
