import Foundation
import MachOKit
import SwiftDeclaration
@_spi(Support) import SwiftIndexing
@_spi(Support) import SwiftSpecialization
import SwiftStdlibToolbox
@_spi(Support) import TypeRelationships

/// Per-image Swift interface index: MachOSwiftSection's
/// `SwiftDeclarationIndexer` as RuntimeViewer uses it — keyed by the image path
/// the sections go by, with the image's relationship table built beside it.
///
/// This is the Swift counterpart of `RuntimeObjCInterfaceIndexer`, and the two
/// are built the same way (Evolution 0008): the library parses, this wrapper
/// adapts it, and the section actor above translates into RuntimeViewer domain
/// types. `RuntimeSwiftSection` drives interface generation and generic
/// specialization directly off `upstream`; this wrapper does not gate that.
///
/// How this image's types and protocols relate is in `relationshipTable`,
/// complete once `prepare()` returns. It speaks for this image alone:
/// `RuntimeSwiftSectionFactory` files it in the engine's
/// `RuntimeRelationshipGraphStore`, where the questions across images are asked.
///
/// The factory holds one more of these, over no image of its own, as the
/// aggregate generic specialization reads: `addSubIndexer(_:)` registers every
/// per-image indexer with it, which is how `upstream`'s own cross-image lookups
/// and `conformanceProvider` span all indexed images. The Objective-C side has
/// no aggregate, since nothing there reads across images but the graph.
///
/// `@unchecked Sendable`: `upstream` and `imagePath` are immutable `let`s and
/// everything else is `@Mutex`-guarded.
@dynamicMemberLookup
final class RuntimeSwiftInterfaceIndexer<Reading: RuntimeImageReading>: @unchecked Sendable {
    typealias MachO = Reading.MachO

    // MARK: - Indexed Image

    /// The dyld-canonical path this indexer's image is cached under — the key
    /// `RuntimeSwiftSectionFactory.sections` uses, and therefore the one the
    /// image's relationship table carries. Not the same string as
    /// `machO.imagePath`; see `init`.
    let imagePath: String

    // MARK: - Upstream Indexer

    /// The upstream `MachOSwiftSection` indexer. Exposed (`internal`) because
    /// `RuntimeSwiftSection` drives interface generation, member-address
    /// lookup and generic specialization directly off its full API.
    let upstream: SwiftDeclarationIndexer<MachO>

    /// Transparent read-through to `upstream`: any property this wrapper does
    /// not declare itself resolves against `SwiftDeclarationIndexer`, so
    /// `RuntimeSwiftSection` can treat the wrapper as its indexer for
    /// interface-generation reads (`allTypeDefinitions`, `rootTypeDefinitions`,
    /// …) without spelling out `.upstream`. Methods are not key-path-
    /// expressible, so the upstream methods the codebase needs are exposed as
    /// explicit wrapper methods.
    subscript<Value>(dynamicMember keyPath: KeyPath<SwiftDeclarationIndexer<MachO>, Value>) -> Value {
        upstream[keyPath: keyPath]
    }

    // MARK: - Relationships

    /// How the image's types and protocols relate, and which of them are
    /// Objective-C ones as well; `nil` until `prepare()` returns, and for the
    /// factory's aggregate, which is never prepared.
    @Mutex
    private(set) var relationshipTable: SwiftRelationshipTable? = nil

    // MARK: - Aggregated Images

    /// Per-image indexers registered via `addSubIndexer`, in the order
    /// `upstream` holds their upstream indexers. Empty on a section's own
    /// indexer.
    @Mutex
    private var subIndexers: [RuntimeSwiftInterfaceIndexer] = []

    /// The provider `conformanceProvider` hands out, built on first read and
    /// dropped by `addSubIndexer` and `removeSubIndexer`. Only the aggregate's
    /// is ever read.
    @Mutex
    private var currentConformanceProvider: IndexerConformanceProvider<MachO>? = nil

    // MARK: - Init

    /// `machO` and `imagePath` are bound here and never change; `eventHandlers`
    /// is forwarded straight to the upstream indexer (`RuntimeSwiftSection`
    /// builds the progress-event handler). Mirrors
    /// `RuntimeObjCInterfaceIndexer.init`, which likewise takes both.
    ///
    /// `imagePath` is passed in rather than read off `machO` because the two are
    /// not interchangeable: the factories key their section caches by the
    /// dyld-canonical path that `DyldUtilities.patchImagePathForDyld` produces,
    /// while `machO.imagePath` is whatever dyld reported. A relationship table
    /// filed under the latter names types whose section is not found on the way
    /// back (`RuntimeRelatedTypeObjects`).
    ///
    /// `configuration` is fixed for the indexer's lifetime. Callers pass
    /// `RuntimeSwiftSection.indexConfiguration`; the indexer has no say in it.
    init(
        machO: MachO,
        imagePath: String,
        configuration: SwiftDeclarationIndexConfiguration,
        eventHandlers: [SwiftIndexEvents.Handler] = []
    ) {
        self.imagePath = imagePath
        self.upstream = .init(configuration: configuration, eventHandlers: eventHandlers, in: machO)
    }

    // MARK: - Preparation

    /// Run the upstream extraction, then read the relationship table out of it.
    /// Called once, by `RuntimeSwiftSection.init`.
    ///
    /// Eager by design: the table names every type of the image, which is paid
    /// once while the image is indexed rather than by the first query to reach
    /// it.
    func prepare(progressContinuation: LoadingEventContinuation? = nil) async throws {
        try await upstream.prepare()

        progressContinuation?.yield(RuntimeObjectsLoadingEvent.progress(RuntimeObjectsLoadingProgress(
            phase: .indexingSwiftSubclasses,
            itemDescription: "",
            currentCount: 0,
            totalCount: upstream.allTypeDefinitions.count
        )))
        relationshipTable = try await SwiftRelationshipTable(indexer: upstream, imagePath: imagePath)
    }

    // MARK: - Names

    /// The type of this image whose mangled name — `RuntimeObject.name` of a
    /// Swift type — is `mangledName`; `nil` for another image's type.
    func typeName(forMangledName mangledName: String) -> SwiftDeclaration.TypeName? {
        upstream.typeName(forMangledName: mangledName)
    }

    /// `typeName(forMangledName:)` for protocols, the `@objc` ones declared in
    /// Swift included.
    func protocolName(forMangledName mangledName: String) -> SwiftDeclaration.ProtocolName? {
        upstream.protocolName(forMangledName: mangledName)
    }

    // MARK: - Aggregation

    /// Register a per-image indexer with this aggregate: its `upstream` goes to
    /// `upstream.addSubIndexer`, so the upstream's own cross-image lookups
    /// (`allAllTypeDefinitions`, …) see the image. Callers pass
    /// `RuntimeSwiftInterfaceIndexer` values and never reach for `.upstream`;
    /// `RuntimeSwiftSectionFactory` calls it as each section is created.
    ///
    /// Both registrations happen under `subIndexers`' lock, because
    /// `removeSubIndexer` has to address the upstream one *by index* and can
    /// only do that if the two arrays stay in lockstep. Registering outside the
    /// lock leaves a window in which two concurrent calls interleave the two
    /// appends differently and the arrays permanently disagree.
    ///
    /// Drops the conformance provider, so the next specializer reads one that
    /// covers this image too; see `conformanceProvider`.
    func addSubIndexer(_ subIndexer: RuntimeSwiftInterfaceIndexer) {
        _subIndexers.withLock { subIndexers in
            upstream.addSubIndexer(subIndexer.upstream)
            subIndexers.append(subIndexer)
        }
        currentConformanceProvider = nil
    }

    /// Detach a previously registered per-image indexer, undoing both the local
    /// registration and the upstream one.
    ///
    /// **`addSubIndexer` without this is a leak, not an inconvenience.** This
    /// aggregate lives as long as its factory — i.e. as long as the owning
    /// `RuntimeEngine` — so a registration that is never undone pins that
    /// image's whole declaration graph (including the definitions' `NodeStore`)
    /// for the engine's lifetime, and `removeSection(for:)` reclaims nothing
    /// however carefully it drops its own entry.
    ///
    /// The upstream API removes *by index*, so this takes the lock for the whole
    /// operation and uses one index for both arrays — see `addSubIndexer`.
    /// Identity comparison, not equality: two indexers over the same image are
    /// still two indexers.
    ///
    /// Drops the conformance provider as well: its class hierarchy would go on
    /// offering the removed image's classes, and keep their type names alive.
    func removeSubIndexer(_ subIndexer: RuntimeSwiftInterfaceIndexer) {
        _subIndexers.withLock { subIndexers in
            guard let index = subIndexers.firstIndex(where: { $0 === subIndexer }) else { return }
            subIndexers.remove(at: index)
            upstream.removeSubIndexer(at: index)
        }
        currentConformanceProvider = nil
    }

    /// The conformance provider every generic specializer over this aggregate
    /// reads, shared until the next `addSubIndexer` or `removeSubIndexer`.
    ///
    /// A provider builds the class hierarchy behind a class-bound parameter's
    /// candidates once, over the images registered at that moment, and never
    /// refreshes it. So it is shared — a provider per request walked every
    /// indexed class again each time — and replaced once an image is added or
    /// removed: a provider kept for good left the new image's subclasses out of
    /// the candidates.
    var conformanceProvider: IndexerConformanceProvider<MachO> {
        _currentConformanceProvider.withLock { currentConformanceProvider in
            if let currentConformanceProvider {
                return currentConformanceProvider
            }
            let conformanceProvider = IndexerConformanceProvider(indexer: upstream)
            currentConformanceProvider = conformanceProvider
            return conformanceProvider
        }
    }
}
