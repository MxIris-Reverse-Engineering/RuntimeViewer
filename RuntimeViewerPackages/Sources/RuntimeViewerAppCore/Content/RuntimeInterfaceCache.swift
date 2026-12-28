import Foundation
import RuntimeViewerCore
import RuntimeViewerArchitectures

/// Per-document LRU cache of generated runtime-object interfaces.
///
/// Navigation constantly rebinds `ContentTextViewModel` (every push, tab
/// switch, back/forward step), and every rebind used to re-fetch the
/// interface over XPC even when the object was viewed seconds earlier.
/// This cache sits between the content pipeline and the engine so a
/// revisit renders from memory — the only remaining cost is the off-main
/// attributed-string build.
///
/// Scope and invalidation:
/// - One instance per `DocumentState`, keyed by `(object, options)`. The
///   object is the one the *returned interface* names, which is not always
///   the one that was asked about: a link click resolves a synthetic target
///   into the defining section's authoritative `RuntimeObject`, and it is
///   that object the navigation and the destination view model then use.
/// - A request may ask for a C record its image's C++ section claimed to be
///   answered with that C++ class (`answersClaimedRecordsWithCPlusPlusClasses`;
///   proposal `cplusplus-records-from-objc-encodings`). Only the content
///   pane's link resolution asks so: what opens a C record as a C object —
///   Open Quickly, a bookmark, a Find hit — shows its C page, so the tab, the
///   history and the page's links read it as the object they name. Such a
///   request is its own request key (`Key`), never answered from the C page an
///   unflagged request stored.
/// - Any `dataChangePublisher` event and any session the document puts in
///   place — another engine, the same engine starting over on a new process —
///   flushes the whole cache. Both are rare, and a conservative full flush
///   can never serve a stale interface after the runtime data set changed
///   (image loads and reloads broadcast `.fullReload`; injection lands as
///   either a reload or an engine swap).
/// - `nil` results and errors are never cached: a "not found" can become
///   found once another image loads, and dead-link re-fetches are cheap.
/// - Bulk consumers (interface export, MCP) deliberately bypass this cache
///   and talk to the engine directly — a bulk sweep would evict exactly
///   the entries navigation is about to revisit.
///
/// Concurrency: `@MainActor`, like every other document-scoped service.
/// Concurrent requests for the same key share one in-flight fetch task, so
/// a link click's resolution fetch and the destination view model's display
/// fetch cost one engine round-trip between them. A fetch that outlives an
/// invalidation still returns its value to the caller but is not stored
/// (generation token), so a flush can never be undone by a straggler.
@MainActor
public final class RuntimeInterfaceCache {
    /// Fetches an interface from the engine. Injectable so tests can count
    /// fetches, simulate failures, and control timing. The default reads
    /// `documentState.runtimeEngine` at call time because the engine can be
    /// swapped mid-document, and passes the third argument on as
    /// `RuntimeEngine.interface(for:options:answersClaimedRecordsWithCPlusPlusClasses:)`'s.
    typealias Fetcher = @Sendable (
        RuntimeObject,
        RuntimeObjectInterface.GenerationOptions,
        _ answersClaimedRecordsWithCPlusPlusClasses: Bool
    ) async throws -> RuntimeObjectInterface?

    /// Cache identity for one generated interface, and for one request.
    ///
    /// The object half is `RuntimeObjectKey` — `(imagePath, name, kind)` —
    /// not the whole `RuntimeObject`. It is the identity
    /// `RuntimeSwiftSection.interfaceByObject` already uses for the very
    /// interfaces this cache stores, so a finer key here could only produce
    /// misses the engine itself does not have. `RuntimeObject` compares and
    /// hashes by the same identity, but keying on the object would keep each
    /// entry's whole `children` subtree alive for as long as the entry lives.
    ///
    /// `answersClaimedRecordsWithCPlusPlusClasses` is set on request keys
    /// only: an interface is filed under the object it names, which the flag
    /// already decided, so every storage key leaves it off. A flagged request
    /// for a C record therefore never reads the C page stored under the same
    /// object — it learns its storage key through `storageKeysByRequestKey`.
    /// The flag is dropped for objects whose answer it cannot change, so a
    /// link to one shares the entry its page was shown from.
    private struct Key: Hashable {
        let objectKey: RuntimeObjectKey
        let options: RuntimeObjectInterface.GenerationOptions
        let answersClaimedRecordsWithCPlusPlusClasses: Bool

        init(object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions, answersClaimedRecordsWithCPlusPlusClasses: Bool = false) {
            self.objectKey = object.key
            self.options = options
            self.answersClaimedRecordsWithCPlusPlusClasses = answersClaimedRecordsWithCPlusPlusClasses
                && Self.answerCanDependOnClaimedRecords(of: object)
        }

        /// Whether the engine may answer a request for `object` otherwise with
        /// `answersClaimedRecordsWithCPlusPlusClasses` than without: a C struct
        /// or union, which a C++ class may have claimed, and a C++ name, which
        /// the engine falls back to a C union for when no C++ section knows it.
        private static func answerCanDependOnClaimedRecords(of object: RuntimeObject) -> Bool {
            switch object.kind {
            case .c, .cPlusPlus: true
            case .objc, .swift: false
            }
        }
    }

    private enum Entry {
        case inFlight(Task<RuntimeObjectInterface?, Swift.Error>)
        case ready(RuntimeObjectInterface)
    }

    /// Maximum number of `.ready` entries. 16 covers the tab strip plus a
    /// realistic back/forward window; a typical interface is tens of
    /// kilobytes of `SemanticString`, so the worst case stays bounded even
    /// with a few `UIView.h`-scale outliers in the mix.
    private let capacity: Int

    private let fetcher: Fetcher

    private var entries: [Key: Entry] = [:]

    /// Keys of `.ready` entries, least recently used first. In-flight
    /// entries are not tracked here — they either graduate to `.ready`
    /// (and enter this list) or are removed.
    private var readyKeysByRecency: [Key] = []

    /// Learned redirects from a request key to the key its answer was filed
    /// under. Filing by `interface.object` is what makes the post-push
    /// display fetch hit, but it leaves the *request* key holding nothing —
    /// so without this table a second click on the same type token misses
    /// forever while its answer sits one key over, and regenerates the whole
    /// interface with every detail flag the content pane is using.
    ///
    /// Two kinds of request reach this table. `RuntimeObjectKey` folds
    /// identity to `(imagePath, name, kind)`, and the click site can only
    /// stamp the *displaying* object's `imagePath` onto its synthetic
    /// target, so a cross-image link files its answer under the defining
    /// image's key. And a request answered with another kind of object in
    /// the same image: a C struct or union the image's C++ section claimed
    /// opens as that C++ class when the request asks so
    /// (`answersClaimedRecordsWithCPlusPlusClasses`), and a C++ page links an
    /// Objective-C class as a C++ class (proposal
    /// `cplusplus-records-from-objc-encodings`). A flagged request for a C
    /// record always records one, even when it is answered with the C record
    /// itself: its request key carries the flag, which no storage key does. A
    /// same-image link to any other object of the kind it names resolves to
    /// its own key and records no redirect at all. The engine answers each of
    /// these requests the same whatever was asked before it — a claimed
    /// record's answer does not wait for the image's C++ objects to be listed
    /// — so a redirect stays right until a data change flushes the table.
    ///
    /// Redirects outlive their target's eviction. A stale one costs one
    /// extra dictionary lookup and then misses exactly as it would have
    /// anyway. The store rewrites it — *including erasing it* when a request
    /// starts answering to itself, which is the one case where leaving it
    /// would hide a correct entry instead of merely costing a miss.
    private var storageKeysByRequestKey: [Key: Key] = [:]

    /// Bumped by `invalidateAll()`. A fetch only stores its result when the
    /// generation it started under is still current.
    private var generation = 0

    private let disposeBag = DisposeBag()

    init(documentState: DocumentState, capacity: Int = 16, fetcher: Fetcher? = nil) {
        self.capacity = capacity
        // `weak`: DocumentState owns this cache, and the fetch task can
        // outlive a closing document — a strong capture would cycle, an
        // unowned one would crash a straggler fetch.
        self.fetcher = fetcher ?? { [weak documentState] object, options, answersClaimedRecordsWithCPlusPlusClasses in
            guard let documentState else { throw CancellationError() }
            return try await documentState.runtimeEngine.interface(
                for: object,
                options: options,
                answersClaimedRecordsWithCPlusPlusClasses: answersClaimedRecordsWithCPlusPlusClasses
            )
        }

        // A session put in place → flush: another engine, the same one
        // starting over, the document starting its background work; every
        // data-change event on the current engine → flush. `flatMapLatest`
        // unsubscribes from the previous engine's publisher the moment a new
        // session lands.
        let sessionPutInPlace = documentState.$runtimeEngineSession
            .asObservable()
            .skip(1)
            .map { _ in () }
        let engineDataChanged = documentState.$runtimeEngineSession
            .asObservable()
            .flatMapLatest { runtimeEngineSession in
                runtimeEngineSession.engine.dataChangePublisher.asObservable().map { _ in () }
            }
        Observable.merge(sessionPutInPlace, engineDataChanged)
            .subscribeOnNextMainActor { [weak self] in
                guard let self else { return }
                invalidateAll()
            }
            .disposed(by: disposeBag)
    }

    /// Returns the cached interface for `(object, options)`, fetching and
    /// caching it on a miss. Concurrent calls for the same key await one
    /// shared fetch.
    ///
    /// - Parameter answersClaimedRecordsWithCPlusPlusClasses: answer a C
    ///   struct or union the image's C++ section claimed with that C++ class,
    ///   as the sidebar lists it — what the content pane asks when it resolves
    ///   a link, and nothing else (proposal `cplusplus-records-from-objc-encodings`).
    public func interface(
        for object: RuntimeObject,
        options: RuntimeObjectInterface.GenerationOptions,
        answersClaimedRecordsWithCPlusPlusClasses: Bool = false
    ) async throws -> RuntimeObjectInterface? {
        let key = Key(object: object, options: options, answersClaimedRecordsWithCPlusPlusClasses: answersClaimedRecordsWithCPlusPlusClasses)
        // A previous fetch under this request key may have filed its answer
        // elsewhere (see `storageKeysByRequestKey`); follow the redirect
        // before declaring a miss.
        let lookupKey = storageKeysByRequestKey[key] ?? key

        if let entry = entries[lookupKey] {
            switch entry {
            case .ready(let interface):
                markRecentlyUsed(lookupKey)
                return interface
            case .inFlight(let task):
                return try await task.value
            }
        }

        let fetchGeneration = generation
        let fetcher = fetcher
        // The key's flag, not the caller's: where the key dropped it, the
        // fetch is shared with unflagged requests and must answer them alike.
        let answersClaimedRecordsWithCPlusPlusClasses = key.answersClaimedRecordsWithCPlusPlusClasses
        let task = Task { try await fetcher(object, options, answersClaimedRecordsWithCPlusPlusClasses) }
        // Parked under the redirect target so concurrent callers for the
        // same object join this fetch instead of starting a second one.
        // Resolution is deterministic for a given request, so an existing
        // redirect names the key this fetch is about to store under anyway;
        // a data change would have flushed the table along with the entries.
        entries[lookupKey] = .inFlight(task)

        // Storage below is guarded two ways: the generation token keeps a
        // straggler from resurrecting an entry a flush dropped, and
        // `clearInFlight(_:ifStillOwnedBy:)` keeps this path from deleting
        // an entry a *different* request key's fetch legitimately installed
        // under the same storage key.
        do {
            let interface = try await task.value
            if generation == fetchGeneration {
                clearInFlight(lookupKey, ifStillOwnedBy: task)
                if let interface {
                    // Indexed by the interface's own object, not the
                    // requested one. A link click asks about a *synthetic*
                    // target built at the click site from the clicked token,
                    // stamped with the currently displayed object's
                    // `imagePath` because that is all the click site knows,
                    // and the engine answers with the defining section's
                    // authoritative `RuntimeObject`. That resolved object is
                    // what the push navigates to and what the destination
                    // view model fetches under, so indexing by the request
                    // would make the display fetch a guaranteed miss for
                    // every cross-image link and burn a slot on an entry it
                    // can never match.
                    let storageKey = Key(object: interface.object, options: options)
                    entries[storageKey] = .ready(interface)
                    markRecentlyUsed(storageKey)
                    if storageKey != key {
                        storageKeysByRequestKey[key] = storageKey
                    } else {
                        // This request now answers to itself. A redirect
                        // learned earlier would route the lookup above past
                        // the entry just stored under `key`, leaving a
                        // correct, freshly stored interface permanently
                        // unreachable — every later request for it would
                        // follow the redirect to a key that no longer
                        // describes it.
                        storageKeysByRequestKey[key] = nil
                    }
                    evictBeyondCapacity()
                }
            }
            return interface
        } catch {
            if generation == fetchGeneration {
                clearInFlight(lookupKey, ifStillOwnedBy: task)
            }
            throw error
        }
    }

    /// Removes the in-flight entry only while it is still *this* fetch's.
    ///
    /// Two fetches with different request keys can converge on one storage
    /// key — a link click resolving a synthetic object into O while another
    /// tab is already fetching O directly. Whichever finishes first stores
    /// `.ready` under that shared key; an unconditional delete by the other
    /// would destroy a live entry and strand its key in
    /// `readyKeysByRecency`, where the phantom permanently consumes an LRU
    /// slot and can later evict a healthy neighbour.
    private func clearInFlight(
        _ key: Key,
        ifStillOwnedBy task: Task<RuntimeObjectInterface?, Swift.Error>
    ) {
        guard case .inFlight(let storedTask) = entries[key], storedTask == task else { return }
        entries[key] = nil
    }

    /// Drops every entry and revokes in-flight fetches' right to store
    /// their results. Callers already awaiting a shared fetch still receive
    /// its value — they asked before the flush.
    func invalidateAll() {
        generation &+= 1
        entries.removeAll()
        readyKeysByRecency.removeAll()
        // Redirects describe resolutions made against the old data set; a
        // reload can move a type to a different image.
        storageKeysByRequestKey.removeAll()
    }

    private func markRecentlyUsed(_ key: Key) {
        if let existingIndex = readyKeysByRecency.firstIndex(of: key) {
            readyKeysByRecency.remove(at: existingIndex)
        }
        readyKeysByRecency.append(key)
    }

    private func evictBeyondCapacity() {
        while readyKeysByRecency.count > capacity {
            let evictedKey = readyKeysByRecency.removeFirst()
            entries[evictedKey] = nil
        }
    }
}
