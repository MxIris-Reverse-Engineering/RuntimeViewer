import Foundation
import MachOKit
import ObjCDump
import ObjCIndexing

/// Per-image Objective-C interface index: MachOObjCSection's
/// `ObjCInterfaceIndexer` as RuntimeViewer uses it — created with the
/// relationship table on, its progress translated for the loading stream.
///
/// This is the Objective-C counterpart of `RuntimeSwiftInterfaceIndexer`, and
/// the two are deliberately built the same way (Evolution 0008): the library
/// parses, this wrapper adapts it, and the section actor above translates into
/// RuntimeViewer domain types.
///
/// The upstream indexer is constructed in here because recording relationships
/// is something its caller asks for (`recordsRelationships`). An indexer created
/// without it has no table and says nothing about it, and the Relationships pane
/// would be empty for the image. Here no caller ever holds such an indexer.
///
/// How this image's classes and protocols relate is in `relationshipTable`,
/// read through from `upstream` and complete once `prepare()` returns. It speaks
/// for this image alone: `RuntimeObjCSectionFactory` files it in the engine's
/// `RuntimeRelationshipGraphStore`, where the questions across images are asked.
@dynamicMemberLookup
final class RuntimeObjCInterfaceIndexer<Reading: RuntimeImageReading>: Sendable {
    typealias MachO = Reading.MachO

    // MARK: - Upstream Indexer

    /// The upstream `MachOObjCSection` indexer. Exposed (`internal`) because
    /// `RuntimeObjCSection` hands it to `ObjCInterfaceBuilder` for interface
    /// generation. Mirrors `RuntimeSwiftInterfaceIndexer.upstream`, which
    /// `RuntimeSwiftSection` likewise passes to the generic specializer.
    let upstream: ObjCInterfaceIndexer<MachO>

    /// Transparent read-through to `upstream`: any property this wrapper does
    /// not declare itself resolves against `ObjCInterfaceIndexer`, so
    /// `RuntimeObjCSection` can treat the wrapper as its indexer for
    /// enumeration reads (`classNames`, `protocolNames`, `structNames`, …)
    /// without spelling out `.upstream`. Methods are not key-path-expressible,
    /// so the upstream methods the codebase needs are exposed as explicit
    /// wrapper methods below. Mirrors `RuntimeSwiftInterfaceIndexer`.
    subscript<Value>(dynamicMember keyPath: KeyPath<ObjCInterfaceIndexer<MachO>, Value>) -> Value {
        upstream[keyPath: keyPath]
    }

    // MARK: - Init

    /// Build the upstream indexer for `machO`, and optionally forward its
    /// progress to `progressContinuation`.
    ///
    /// `imagePath` is the dyld-canonical path the section factory caches the
    /// image under. The relationship table carries it, and it is how an answer
    /// finds its way back to the section.
    init(machO: MachO, imagePath: String, progressContinuation: LoadingEventContinuation? = nil) {
        self.upstream = ObjCInterfaceIndexer(
            machO: machO,
            imagePath: imagePath,
            recordsRelationships: true,
            eventHandler: progressContinuation.map { progressContinuation in
                { @Sendable event in
                    guard case .progress(let phase, let itemDescription, let currentCount, let totalCount) = event else { return }
                    progressContinuation.yield(
                        RuntimeObjectsLoadingEvent.progress(
                            RuntimeObjectsLoadingProgress(
                                phase: phase.loadingPhase,
                                itemDescription: itemDescription,
                                currentCount: currentCount,
                                totalCount: totalCount
                            )
                        )
                    )
                }
            }
        )
    }

    // MARK: - Preparation

    /// Run the upstream extraction, which builds the relationship table along
    /// the way.
    func prepare() async throws {
        try await upstream.prepare()
    }

    // MARK: - Upstream Method Forwarding

    /// `@dynamicMemberLookup` forwards property *reads* only, so the upstream
    /// methods the codebase needs are wrapped explicitly.
    ///
    /// The upstream index keeps a record of each class, protocol and category
    /// — its name, its record in the image, the names it refers to — and no
    /// member of any of them. What lists, relates or materializes an object
    /// reads the records; what prints one or reads its members parses it
    /// now, through the `…Info` methods, which read the image as it is at
    /// that moment (proposal `index-memory-slimming`).
    func classRecord(forName name: String) -> ObjCClassRecord? {
        upstream.classRecord(forName: name)
    }

    func protocolRecord(forName name: String) -> ObjCProtocolRecord? {
        upstream.protocolRecord(forName: name)
    }

    func categoryRecord(forName uniqueName: String) -> ObjCCategoryRecord? {
        upstream.categoryRecord(forName: uniqueName)
    }

    /// The class's own `ObjCClassInfo` followed by every superclass's, parsed
    /// now. `session` keeps the superclasses for the rest of a batch.
    func classInfoChain(forName name: String, in session: ObjCResolutionSession? = nil) -> [ObjCClassInfo]? {
        upstream.classInfoChain(forName: name, in: session)
    }

    func protocolInfo(forName name: String, in session: ObjCResolutionSession? = nil) -> ObjCProtocolInfo? {
        upstream.protocolInfo(forName: name, in: session)
    }

    func categoryInfo(forName uniqueName: String, in session: ObjCResolutionSession? = nil) -> ObjCCategoryInfo? {
        upstream.categoryInfo(forName: uniqueName, in: session)
    }

    /// The names along the class's superclass chain, the class first, as
    /// `classInfoChain(forName:in:)` lists them, read without parsing any
    /// member.
    func superclassNames(ofClassNamed name: String) -> [String] {
        upstream.superclassNames(ofClassNamed: name)
    }

    /// Whether this image provably does not export the class named
    /// `className`: no exported symbol publishes its class object, as
    /// `prepare()` read it. `false` is no evidence either way — the class may
    /// be exported, be another image's, have been supplied by a host with no
    /// class object to judge, or sit in an image with no export information.
    /// A `Bool` rather than the upstream `ObjCExportStatus?`: this definite
    /// negative is the one answer RuntimeViewer acts on, and the type lives in
    /// `ObjCMetadataSource`, a product this target does not depend on.
    func isClassDefinitelyNotExported(named className: String) -> Bool {
        upstream.exportStatus(ofClassNamed: className)?.isDefinitelyNotExported ?? false
    }
}
