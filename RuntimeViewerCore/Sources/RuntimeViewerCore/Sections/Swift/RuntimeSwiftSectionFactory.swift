@_spi(Support) import SwiftDeclaration
@_spi(Support) import SwiftDeclarationRendering
@_spi(Support) import SwiftIndexing
@_spi(Support) import SwiftSpecialization
@_spi(Support) import SwiftPrinting
@_spi(Support) import SwiftInterface
@_spi(Support) import SwiftPrivateDiscriminators
@_spi(Internals) import SwiftInspection
import Demangling
import Foundation
import FoundationToolbox
import FrameworkToolbox
import MachOKit
import MachODependencies
import MachOObjCSection
import MachOSwiftSection
import OrderedCollections
import Semantic
import MetaCodable

@Loggable(.private)
actor RuntimeSwiftSectionFactory<Reading: RuntimeImageReading>: RuntimeSwiftSectionProviding {
    typealias MachO = Reading.MachO
    /// The originating typeName, the indexed entry and the key of the section
    /// that registered it, produced by
    /// `RuntimeSwiftSection.candidateIDMapping()`. The typeName is preserved
    /// so the eventual `EngineError.unindexedCandidate` (and any internal
    /// logging) can surface a human-readable name even when the lookup is
    /// driven by the opaque mangled candidate ID.
    ///
    /// `imagePath` is how a jump finds the defining section. The entry's image
    /// cannot be asked: a file names itself by its install name, which is not
    /// the path its sections are keyed by, and neither is an `@rpath` name
    /// dyld reports for an image it loaded.
    typealias IndexedTypeEntry = (
        typeName: SwiftDeclaration.TypeName,
        entry: MachOIndexedValue<MachO, TypeDefinition>,
        imagePath: String,
    )

    /// The originating protocolName, the defining image and its section's
    /// key, produced by `RuntimeSwiftSection.protocolCandidateIDMapping()`.
    /// `protocolName` is kept symmetric with `IndexedTypeEntry` for
    /// diagnostics.
    typealias IndexedProtocolEntry = (
        protocolName: SwiftDeclaration.ProtocolName,
        machO: MachO,
        imagePath: String,
    )

    /// Cross-image aggregate for generic specialization: every per-image
    /// indexer registers here. It parses no image of its own.
    let indexer: RuntimeSwiftInterfaceIndexer<Reading>

    /// The engine's relationship graph, which holds the Swift table of every
    /// image with a section here: filed when the section is registered, taken
    /// out when it is dropped.
    let relationshipGraphStore: RuntimeRelationshipGraphStore

    /// Where the images behind the sections come from.
    let catalog: any RuntimeImageCatalog<Reading>

    private var sections: [String: RuntimeSwiftSection<Reading>] = [:]

    /// Builds under way, keyed like `sections`. A request for an image that is
    /// being built waits for that build instead of starting a second one; see
    /// `RuntimeSectionBuild`.
    private var sectionBuilds: [String: RuntimeSectionBuild<RuntimeSwiftSection<Reading>>] = [:]

    /// Cross-image mangled candidate ID → indexed type, populated as each
    /// section registers. Replaces the prior O(n) walk over
    /// `indexer.allAllTypeDefinitions` (which re-mangled every typeName on
    /// every inner-request fetch) with an O(1) dictionary lookup.
    ///
    /// The section that registered first owns the canonical entry, mirroring
    /// `allAllTypeDefinitions`'s `result.merge(... { current, _ in current })`
    /// merge strategy: stdlib types appear in multiple loaded dylibs (e.g.
    /// interposed builds), and a type imported from C in every image that uses
    /// it. When that section goes, the next one that defines the type takes
    /// over; see `RuntimeDefiningImageTable`.
    private var indexedTypesByCandidateID = RuntimeDefiningImageTable<IndexedTypeEntry>(imagePath: { $0.imagePath })

    /// Cross-image protocol mangled name → defining image, kept separate from
    /// `indexedTypesByCandidateID` so a protocol candidate never masks a
    /// nominal-type candidate consumed by generic specialization. Same
    /// lifecycle as the type table.
    private var indexedProtocolsByCandidateID = RuntimeDefiningImageTable<IndexedProtocolEntry>(imagePath: { $0.imagePath })

    /// The runtime name of an Objective-C protocol → the image that declares
    /// it as an `@objc` protocol in Swift, populated as each section
    /// registers, keyed like `sections`. The copy another image holds of such
    /// a protocol finds its Swift face through it
    /// (`RuntimeEngine.counterpart(for:)`). Same lifecycle as the candidate
    /// tables; an entry is the image's path, which is all there is to know.
    private var declaringImagePathsByObjCProtocolName = RuntimeDefiningImageTable<String>(imagePath: { $0 })

    /// `placeholderImage` stands behind the aggregate indexer, which parses no
    /// image of its own; any image of the catalog will do.
    ///
    /// `relationshipGraphStore` is the one the engine's Objective-C factory and
    /// relationship resolvers are given too.
    init(catalog: any RuntimeImageCatalog<Reading>, placeholderImage: MachO, relationshipGraphStore: RuntimeRelationshipGraphStore) {
        self.catalog = catalog
        self.relationshipGraphStore = relationshipGraphStore
        // The aggregate is never prepared, so it never resolves a dependency
        // closure; it gets what no image's dependencies are looked for in.
        self.indexer = RuntimeSwiftInterfaceIndexer<Reading>(
            machO: placeholderImage,
            imagePath: "",
            configuration: RuntimeSwiftSection<Reading>.indexConfiguration(dependencySearchPaths: catalog.dependencySearchPaths(forImageAt: ""))
        )
    }

    /// The index configuration of the Swift indexer of the image at
    /// `imagePath`, fixed for the indexer's lifetime; see
    /// `RuntimeSwiftSection.indexConfiguration(dependencySearchPaths:)`. Its
    /// dependencies are looked for where the catalog says that image's are.
    nonisolated func indexConfiguration(forImageAt imagePath: String) -> SwiftDeclarationIndexConfiguration {
        RuntimeSwiftSection<Reading>.indexConfiguration(dependencySearchPaths: catalog.dependencySearchPaths(forImageAt: imagePath))
    }

    /// Where the static field layout of the image at `imagePath`, read from a
    /// file, finds the images its fields' types come from.
    nonisolated func staticLayoutDependencyResolution(forImageAt imagePath: String) -> StaticLayoutDependencyResolution {
        .dependencyClosure(searchPaths: catalog.dependencySearchPaths(forImageAt: imagePath))
    }

    func existingSection(for imagePath: String) -> RuntimeSwiftSection<Reading>? {
        sections[imagePath]
    }

    func hasCachedSection(for path: String) -> Bool {
        sections[path] != nil
    }

    /// Every image path with a cached `RuntimeSwiftSection` — the canonical
    /// (dyld-patched) keys under which `section(for:)` registered them.
    /// See `RuntimeObjCSectionFactory.cachedImagePaths`.
    var cachedImagePaths: Set<String> {
        Set(sections.keys)
    }

    /// O(1) lookup of the indexed type backing a `candidateID` (the mangled
    /// string carried over the wire by `RuntimeSpecializationRequest.Candidate.id`).
    /// Returns `nil` if the candidate's defining image has not been indexed
    /// — typically a candidate from an image that was unloaded between
    /// request and selection.
    func indexedType(forCandidateID candidateID: String) -> IndexedTypeEntry? {
        indexedTypesByCandidateID[candidateID]
    }

    /// O(1) lookup of the protocol backing a mangled protocol-name string.
    /// Returns `nil` when the protocol's defining image is not indexed.
    func indexedProtocol(forCandidateID candidateID: String) -> IndexedProtocolEntry? {
        indexedProtocolsByCandidateID[candidateID]
    }

    /// The image that declares the `@objc` protocol an Objective-C protocol
    /// record of `runtimeName` belongs to, among the images indexed right now.
    func imagePath(declaringObjCProtocolNamed runtimeName: String) -> String? {
        declaringImagePathsByObjCProtocolName[runtimeName]
    }

    func imagePath(definingTypeWithCandidateID candidateID: String) -> String? {
        indexedTypesByCandidateID[candidateID]?.imagePath
    }

    func imagePath(definingProtocolWithCandidateID candidateID: String) -> String? {
        indexedProtocolsByCandidateID[candidateID]?.imagePath
    }

    func section(for imagePath: String, progressContinuation: LoadingEventContinuation?) async throws -> (isExisted: Bool, section: RuntimeSwiftSection<Reading>) {
        if let section = sections[imagePath] {
            #log(.debug, "Using cached Swift section for: \(imagePath, privacy: .public)")
            return (true, section)
        }
        let section = try await sectionBuild(for: imagePath).section(forwardingProgressTo: progressContinuation)
        return (false, section)
    }

    /// The build under way for `imagePath`, starting one when there is none.
    ///
    /// The finished section is registered — cached, set up and its candidate
    /// IDs recorded — from inside the build, before any waiter is released. A
    /// build that fails leaves nothing behind, and the next request starts
    /// afresh.
    private func sectionBuild(for imagePath: String) -> RuntimeSectionBuild<RuntimeSwiftSection<Reading>> {
        if let sectionBuild = sectionBuilds[imagePath] {
            #log(.debug, "Joining the Swift section build under way for: \(imagePath, privacy: .public)")
            return sectionBuild
        }
        #log(.debug, "Creating Swift section for: \(imagePath, privacy: .public)")
        let catalog = catalog
        let sectionBuild = RuntimeSectionBuild<RuntimeSwiftSection<Reading>> { [self] relayContinuation in
            do {
                guard let machO = catalog.machO(forImagePath: imagePath) else {
                    #log(.error, "No image to build a Swift section for: \(imagePath, privacy: .public)")
                    throw RuntimeSwiftSection<Reading>.Error.imageNotFound
                }
                let section = try await RuntimeSwiftSection(imagePath: imagePath, machO: machO, factory: self, progressContinuation: relayContinuation)
                await registerBuiltSection(section, for: imagePath)
                return section
            } catch {
                await discardSectionBuild(for: imagePath)
                throw error
            }
        }
        sectionBuilds[imagePath] = sectionBuild
        return sectionBuild
    }

    /// Built the way `sectionBuild(for:)` builds one, from the same image and
    /// the same index configuration, and then left alone: not registered, so
    /// nothing here keeps it or reaches its definitions.
    func makeUncachedSection(for imagePath: String) async throws -> RuntimeSwiftSection<Reading>? {
        guard let machO = catalog.machO(forImagePath: imagePath) else {
            #log(.error, "No image to build an uncached Swift section for: \(imagePath, privacy: .public)")
            return nil
        }
        return try await RuntimeSwiftSection(imagePath: imagePath, machO: machO, factory: self)
    }

    private func registerBuiltSection(_ section: RuntimeSwiftSection<Reading>, for imagePath: String) async {
        sections[imagePath] = section
        sectionBuilds[imagePath] = nil
        // Before the first suspension, so that a removal arriving in one finds
        // the table and takes it out.
        if let relationshipTable = section.indexer.relationshipTable {
            relationshipGraphStore.insert(relationshipTable)
        }
        await section.setupForFactory(self)
        let indexedTypes = await section.candidateIDMapping()
        let indexedProtocols = await section.protocolCandidateIDMapping()
        let objcProtocolRuntimeNames = await section.objcProtocolRuntimeNames()
        // The image can lose its section while the section is asked: its names
        // must not go into the tables after its entries were taken out, where
        // they would stand for an image that is no longer indexed.
        guard sections[imagePath] === section else {
            indexer.removeSubIndexer(section.indexer)
            #log(.debug, "Swift section removed while it was being registered")
            return
        }
        for (candidateID, indexedType) in indexedTypes {
            indexedTypesByCandidateID.register(indexedType, for: candidateID)
        }
        for (candidateID, indexedProtocol) in indexedProtocols {
            indexedProtocolsByCandidateID.register(indexedProtocol, for: candidateID)
        }
        for runtimeName in objcProtocolRuntimeNames {
            declaringImagePathsByObjCProtocolName.register(imagePath, for: runtimeName)
        }
        #log(.debug, "Swift section created and cached")
    }

    private func discardSectionBuild(for imagePath: String) {
        sectionBuilds[imagePath] = nil
    }

    /// Drop an image's section, detaching its indexer from the aggregate and
    /// taking its table out of the relationship graph.
    ///
    /// The detach is what actually frees memory: `indexer` outlives every
    /// section, so dropping the `sections` entry alone leaves the image's whole
    /// declaration graph reachable through `indexer.subIndexers`. See
    /// `RuntimeSwiftInterfaceIndexer.removeSubIndexer(_:)`. The graph outlives
    /// the section too.
    func removeSection(for imagePath: String) {
        if let section = sections.removeValue(forKey: imagePath) {
            indexer.removeSubIndexer(section.indexer)
        }
        relationshipGraphStore.removeSwiftTable(forImagePath: imagePath)
        // The names this image stood for go to the next image still indexed
        // that defines them.
        indexedTypesByCandidateID.removeEntries(ofImageAt: imagePath)
        indexedProtocolsByCandidateID.removeEntries(ofImageAt: imagePath)
        declaringImagePathsByObjCProtocolName.removeEntries(ofImageAt: imagePath)
    }

    func removeAllSections() {
        for (imagePath, section) in sections {
            indexer.removeSubIndexer(section.indexer)
            relationshipGraphStore.removeSwiftTable(forImagePath: imagePath)
        }
        sections.removeAll()
        indexedTypesByCandidateID.removeAll()
        indexedProtocolsByCandidateID.removeAll()
        declaringImagePathsByObjCProtocolName.removeAll()
    }
}

extension RuntimeSwiftSectionFactory where Reading == RuntimeLoadedImageReading {
    /// A factory over the images dyld loaded into this process, on its own:
    /// with a relationship graph no other factory files tables in.
    init() {
        self.init(catalog: RuntimeProcessImageCatalog(), placeholderImage: .current(), relationshipGraphStore: RuntimeRelationshipGraphStore())
    }
}
