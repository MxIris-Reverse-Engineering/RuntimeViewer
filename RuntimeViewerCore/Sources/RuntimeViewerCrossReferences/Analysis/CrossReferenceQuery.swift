#if SwiftDisassembler
import Foundation
import FoundationToolbox
import MachO
import RuntimeViewerCore
import CrossReferenceAnalysis
import AnnotatedDisassembly

/// Answers the cross-reference commands in the process that serves the
/// engine, against that process's images.
///
/// Callees decode one function. Callers and a type's references are found in
/// the images the engine has indexed: those that cannot reference the subject
/// are filtered out first — by the symbols they import, the images they link
/// and the selectors they reference — and the rest are read a few at a time
/// on the session's queue. Each is either scanned for the subject alone or,
/// when the options ask for it, read from the image's prepared index, which
/// is prepared now if it is not ready (`prepare(imageAt:options:reportProgress:)`
/// prepares one ahead of the queries). No other image's code is read.
struct CrossReferenceQuery {
    let engine: RuntimeEngine
    let session: CrossReferenceSession
    /// The paths of the images the engine has indexed.
    let indexedImagePaths: @Sendable () async throws -> [String]

    /// `indexedImagePaths` stands in for the engine's own list, which is what
    /// the commands read.
    init(engine: RuntimeEngine, session: CrossReferenceSession, indexedImagePaths: (@Sendable () async throws -> [String])? = nil) {
        self.engine = engine
        self.session = session
        self.indexedImagePaths = indexedImagePaths ?? { try await engine.indexedImagePathList() }
    }

    // MARK: - Callees

    func callees(of subject: RuntimeCrossReferenceSubject, options: RuntimeCrossReferenceQueryOptions) async throws -> RuntimeCrossReferenceQueryResult {
        if case .selector(let selector) = subject {
            throw RuntimeCrossReferenceError.selectorHasNoCallees(selector)
        }
        let (analyzer, generation, _) = try currentAnalyzer(resolving: [subject.imagePath].compactMap { $0 })
        let resolvedSubject = try await resolve(subject, with: analyzer)
        var builder = FunctionReferenceBuilder(analyzer: analyzer)
        var references: [RuntimeCrossReference] = []

        for subjectFunction in resolvedSubject.functions {
            let referencingFunction = builder.reference(for: subjectFunction.function, member: subjectFunction.member)
            let sendingMethods = ObjectiveCMethodName.all(of: subjectFunction.function)
            let madeReferences = analyzer.references(madeBy: subjectFunction.function)
            let targetImageIndices = Set(madeReferences.compactMap { reference -> Int? in
                guard case .function(let location) = reference.target else { return nil }
                return location.imageIndex
            })
            for reference in madeReferences {
                if reference.isRuntimeHelperCall, !options.includesRuntimeHelperCalls { continue }
                let converted = calleeReferences(
                    reference,
                    referencingFunction: referencingFunction,
                    sendingMethods: sendingMethods,
                    analyzer: analyzer,
                    builder: &builder
                )
                references.append(contentsOf: converted.filter { Self.receiverMatches($0, options: options) })
            }
            session.noteFunctionTables(ofImagesAt: targetImageIndices.union([subjectFunction.function.location.imageIndex]), generation: generation)
        }

        if let resultLimit = options.resultLimit, references.count > resultLimit {
            return RuntimeCrossReferenceQueryResult(references: Array(references.prefix(max(0, resultLimit))), isComplete: false)
        }
        return RuntimeCrossReferenceQueryResult(references: references, isComplete: true)
    }

    /// What the wire makes of one reference: one, or one per type for a
    /// mangled name, which names several — `[SwiftUI.Text]` uses `Array` and
    /// `Text`.
    private func calleeReferences(
        _ reference: CodeReference,
        referencingFunction: RuntimeFunctionReference,
        sendingMethods: [ObjectiveCMethodName],
        analyzer: CrossReferenceAnalyzer,
        builder: inout FunctionReferenceBuilder
    ) -> [RuntimeCrossReference] {
        func make(_ kind: RuntimeCrossReferenceKind, _ target: RuntimeCrossReferenceTarget, _ precision: RuntimeCrossReferencePrecision) -> RuntimeCrossReference {
            RuntimeCrossReference(
                referencingFunction: referencingFunction,
                instructionAddress: reference.instructionAddress,
                kind: kind,
                target: target,
                precision: precision,
                isRuntimeHelperCall: reference.isRuntimeHelperCall
            )
        }
        let branchKind: RuntimeCrossReferenceKind = reference.kind == .tailCall ? .tailCall : .call
        switch reference.target {
        case .function(let location):
            if let function = analyzer.function(containing: location), function.location == location {
                return [make(branchKind, .function(builder.reference(for: function)), .exact)]
            }
            return [make(branchKind, .function(builder.unnamedReference(at: location)), .exact)]
        case .importedSymbol(let name):
            return [make(branchKind, .importedSymbol(name: name), .exact)]
        case .messageSend(let selector, let receiver):
            let receiverClassName = ObjectiveCSendMatching.receiverClassName(of: receiver, isSuperSend: false, from: sendingMethods)
            return [make(.messageSend, .selector(name: selector, receiverClassName: receiverClassName), receiverClassName == nil ? .matchedBySelector : .exact)]
        case .superMessageSend(let selector, _):
            return [make(.superMessageSend, .selector(name: selector, receiverClassName: nil), .exact)]
        case .objectiveCClass(let name, _):
            return [make(.typeReference, .type(name: CrossReferenceNaming.displayName(forClassName: name), object: nil), .exact)]
        case .swiftType(let descriptor):
            guard let key = analyzer.swiftTypeIdentity(ofDescriptorAt: descriptor)?.key else { return [] }
            return [make(.typeReference, .type(name: CrossReferenceNaming.displayName(forTypeKey: key), object: nil), .exact)]
        case .swiftTypeName(let name):
            var seenKeys = Set<String>()
            return analyzer.swiftTypeKeys(in: name).filter { seenKeys.insert($0).inserted }.map { key in
                make(.typeReference, .type(name: CrossReferenceNaming.displayName(forTypeKey: key), object: nil), .exact)
            }
        case .indirect(let evidence):
            // No candidates are listed yet: the target is one of the
            // functions the evidence could lead to.
            return [make(.indirectCall, .indirect(tableOffset: evidence.tableOffset, pointerAuthenticationConstant: evidence.pointerAuthenticationConstant), .candidate)]
        case .unrecognized(let address):
            return [make(branchKind, .unrecognizedCode(address: address), .exact)]
        case .objectiveCInstanceVariable, .cString, .constantString:
            // Data a function reads, not code it reaches: the wire has no
            // target for them yet, and the app does not show them.
            return []
        case .selector:
            // A selector handed on rather than sent (MachOSwiftSection
            // proposal cross-reference-recall-gaps): not shown yet.
            return []
        case .dataObject, .objectiveCProtocol, .swiftProtocol:
            // Only a query for data objects or protocols reports these, never
            // the references a function makes.
            return []
        }
    }

    // MARK: - Callers

    func callers(
        of subject: RuntimeCrossReferenceSubject,
        in scope: RuntimeCrossReferenceScope,
        options: RuntimeCrossReferenceQueryOptions,
        reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void
    ) async throws -> RuntimeCrossReferenceQueryResult {
        let startTime = Date()
        let indexedPaths = try await indexedImagePaths()
        let (analyzer, generation, imageIndices) = try currentAnalyzer(resolving: indexedPaths + [subject.imagePath].compactMap { $0 })
        let indexedImages = Set(indexedPaths.compactMap { imageIndices[$0] })
        let resolvedSubject = try await resolve(subject, with: analyzer)
        // Finding the subject kept its image's function table.
        session.noteFunctionTables(ofImagesAt: resolvedSubject.functions.map(\.function.location.imageIndex), generation: generation)
        let keys = resolvedSubject.callerKeys
        let candidates = try candidateImages(for: resolvedSubject, in: scope, among: indexedImages, analyzer: analyzer)
        var builder = FunctionReferenceBuilder(analyzer: analyzer)
        var subjectFunctionsByLocation: [CodeLocation: RuntimeFunctionReference] = [:]
        for subjectFunction in resolvedSubject.functions where subjectFunctionsByLocation[subjectFunction.function.location] == nil {
            subjectFunctionsByLocation[subjectFunction.function.location] = builder.reference(for: subjectFunction.function, member: subjectFunction.member)
        }
        let matcher = CallerMatcher(subject: resolvedSubject, subjectFunctionsByLocation: subjectFunctionsByLocation, options: options)
        let (result, cachedImageCount) = try await scan(
            candidates,
            for: .references(keys),
            generation: generation,
            analyzer: analyzer,
            options: options,
            reportProgress: reportProgress,
            find: { analyzer.references(to: keys, inImageAt: $0) },
            findInIndex: { $0.references(to: keys) },
            convert: { matcher.callerReferences(from: $0, analyzer: analyzer) }
        )
        CrossReferenceQueryLog.answered(
            "Callers",
            candidateCount: candidates.count,
            cachedCount: cachedImageCount,
            referenceCount: result.references.count,
            isComplete: result.isComplete,
            elapsed: Date().timeIntervalSince(startTime)
        )
        return result
    }

    /// The images a scope asks about that can reference the subject, among
    /// the indexed ones.
    func candidateImages(for subject: ResolvedSubject, in scope: RuntimeCrossReferenceScope, among indexedImages: Set<Int>, analyzer: CrossReferenceAnalyzer) throws -> [Int] {
        switch scope {
        case .image(let path):
            return [try Self.indexedImageIndex(forPath: path, among: indexedImages, in: analyzer)]
        case .indexedImages:
            let indexedImages = indexedImages.sorted()
            var candidates = Set<Int>()
            for subjectFunction in subject.functions {
                // A function its own image can always reach; another image
                // through a C or Objective-C name it imports, or — for a
                // Swift name, which no shared cache image keeps among its
                // imports — by linking the function's image.
                candidates.formUnion(analyzer.imageIndices(
                    callingFunctionAt: subjectFunction.function.location,
                    symbolNames: subjectFunction.symbolNames,
                    among: indexedImages
                ))
            }
            for selector in subject.selectors {
                candidates.formUnion(analyzer.imageIndices(referencingSelector: selector, among: indexedImages))
            }
            return candidates.sorted()
        }
    }

    /// The session's analyzer, and the index it gives each of `imagePaths`
    /// that it numbers — renewed first when one of them is an image the
    /// process loaded after the analyzer was made
    /// (``CrossReferenceSession/analyzerIncludingImagesLoaded(since:)``).
    ///
    /// Images loaded since that no query asks about leave the analyzer, and
    /// what was prepared with it, as they are
    /// (``CrossReferenceSession/currentAnalyzer()``). A path the analyzer
    /// does not find renews it only when images were loaded since, once for
    /// all of them — also a path no image answers to, which the renewed
    /// analyzer does not find either; what was prepared survives a renewal.
    private func currentAnalyzer(resolving imagePaths: [String]) throws -> (analyzer: CrossReferenceAnalyzer, generation: Int, imageIndices: [String: Int]) {
        var (analyzer, generation) = try session.currentAnalyzer()
        var imageIndices = Self.imageIndices(forPaths: imagePaths, in: analyzer)
        if imageIndices.count < Set(imagePaths).count, let renewed = try session.analyzerIncludingImagesLoaded(since: generation) {
            (analyzer, generation) = renewed
            imageIndices = Self.imageIndices(forPaths: imagePaths, in: analyzer)
        }
        return (analyzer, generation, imageIndices)
    }

    /// The analyzer's index for each of `paths` it numbers.
    static func imageIndices(forPaths paths: [String], in analyzer: CrossReferenceAnalyzer) -> [String: Int] {
        var imageIndices: [String: Int] = [:]
        for path in Set(paths) {
            if let imageIndex = imageIndex(forPath: path, in: analyzer) {
                imageIndices[path] = imageIndex
            }
        }
        return imageIndices
    }

    /// The analyzer's index for the image a scope names, which the engine
    /// must have indexed.
    static func indexedImageIndex(forPath path: String, among indexedImages: Set<Int>, in analyzer: CrossReferenceAnalyzer) throws -> Int {
        guard let imageIndex = imageIndex(forPath: path, in: analyzer) else {
            throw RuntimeCrossReferenceError.imageNotFound(path: path)
        }
        guard indexedImages.contains(imageIndex) else {
            throw RuntimeCrossReferenceError.imageNotIndexed(path: path)
        }
        return imageIndex
    }

    // MARK: - Type references

    func typeReferences(
        to object: RuntimeObject,
        in scope: RuntimeCrossReferenceScope,
        options: RuntimeCrossReferenceQueryOptions,
        reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void
    ) async throws -> RuntimeCrossReferenceQueryResult {
        let startTime = Date()
        let indexedPaths = try await indexedImagePaths()
        let (analyzer, generation, imageIndices) = try currentAnalyzer(resolving: indexedPaths + [object.imagePath])
        let indexedImages = Set(indexedPaths.compactMap { imageIndices[$0] })
        let type = try resolveType(object, with: analyzer)
        let candidates: [Int]
        switch scope {
        case .image(let path):
            candidates = [try Self.indexedImageIndex(forPath: path, among: indexedImages, in: analyzer)]
        case .indexedImages:
            candidates = type.candidateImages(among: indexedImages.sorted(), analyzer: analyzer)
        }
        // Who the type is, without its children — nested types and
        // specializations, which a reference to it does not need and would
        // carry once per reference.
        let targetObject = RuntimeObject(
            name: object.name,
            displayName: object.displayName,
            kind: object.kind,
            imagePath: object.imagePath,
            children: [],
            properties: object.properties,
            privateDeclarations: object.privateDeclarations
        )
        let target = RuntimeCrossReferenceTarget.type(name: object.displayName, object: targetObject)
        let (result, cachedImageCount) = try await scan(
            candidates,
            for: type.scanKey,
            generation: generation,
            analyzer: analyzer,
            options: options,
            reportProgress: reportProgress,
            find: { type.references(inImageAt: $0, analyzer: analyzer) },
            findInIndex: { type.references(in: $0, analyzer: analyzer) },
            convert: { TypeReferenceConversion.references(from: $0, to: target, analyzer: analyzer) }
        )
        CrossReferenceQueryLog.answered(
            "Type references",
            candidateCount: candidates.count,
            cachedCount: cachedImageCount,
            referenceCount: result.references.count,
            isComplete: result.isComplete,
            elapsed: Date().timeIntervalSince(startTime)
        )
        return result
    }

    /// A type a query asks about, as the analysis tells its references.
    struct ResolvedType: Sendable {
        enum Identity: Sendable {
            /// A class, by where its class object lies: a name alone can be
            /// defined by the macOS and the Mac Catalyst variant of a
            /// framework alike.
            case objectiveCClass(name: String, location: CodeLocation)
            /// A Swift struct, enum or class — a class also as the
            /// Objective-C class it is.
            case swiftType(SwiftTypeIdentity)
        }

        let identity: Identity

        var scanKey: CrossReferenceScanKey {
            switch identity {
            case .objectiveCClass(_, let location):
                return .objectiveCClass(location)
            case .swiftType(let identity):
                return .swiftType(identity.descriptorLocation)
            }
        }

        func references(inImageAt imageIndex: Int, analyzer: CrossReferenceAnalyzer) -> [CodeReference] {
            switch identity {
            case .objectiveCClass(let name, let location):
                return analyzer.references(to: [.objectiveCClass(name)], inImageAt: imageIndex).filter {
                    if case .objectiveCClass(_, location) = $0.target { return true }
                    return false
                }
            case .swiftType(let identity):
                return analyzer.references(toSwiftType: identity, inImageAt: imageIndex)
            }
        }

        /// What ``references(inImageAt:analyzer:)`` finds, read from the
        /// image's prepared index.
        func references(in index: CodeReferenceIndex, analyzer: CrossReferenceAnalyzer) -> [CodeReference] {
            switch identity {
            case .objectiveCClass(let name, let location):
                return index.references(to: [.objectiveCClass(name)]).filter {
                    if case .objectiveCClass(_, location) = $0.target { return true }
                    return false
                }
            case .swiftType(let identity):
                return analyzer.references(toSwiftType: identity, in: index)
            }
        }

        func candidateImages(among candidates: some Sequence<Int>, analyzer: CrossReferenceAnalyzer) -> [Int] {
            switch identity {
            case .objectiveCClass(_, let location):
                return analyzer.imageIndices(referencingObjectiveCClassAt: location, among: candidates)
            case .swiftType(let identity):
                return analyzer.imageIndices(referencingSwiftType: identity, among: candidates)
            }
        }
    }

    /// The type `object` is: an Objective-C class by its runtime name, a
    /// Swift type by its mangling — the name Runtime Viewer gives both — in
    /// the image that defines it.
    func resolveType(_ object: RuntimeObject, with analyzer: CrossReferenceAnalyzer) throws -> ResolvedType {
        guard let imageIndex = Self.imageIndex(forPath: object.imagePath, in: analyzer) else {
            throw RuntimeCrossReferenceError.imageNotFound(path: object.imagePath)
        }
        let notFound = RuntimeCrossReferenceError.typeNotFound(objectName: object.displayName)
        switch object.kind {
        case .objc(.type(.class)):
            guard let location = analyzer.objectiveCClassLocations(named: object.name, inImageAt: imageIndex).first else { throw notFound }
            return ResolvedType(identity: .objectiveCClass(name: object.name, location: location))
        case .swift(.type(.struct)), .swift(.type(.enum)), .swift(.type(.class)):
            guard let location = analyzer.swiftTypeDescriptorLocations(withKey: object.name, inImageAt: imageIndex).first,
                  let identity = analyzer.swiftTypeIdentity(ofDescriptorAt: location)
            else { throw notFound }
            return ResolvedType(identity: .swiftType(identity))
        default:
            throw notFound
        }
    }

    // MARK: - Preparation

    /// Prepares the image ahead of the queries that will read it — or finds
    /// it kept, or joins the preparation under way — and keeps it within
    /// `options.residentByteLimit`. The image must be indexed.
    ///
    /// The first preparation of the process's images also reads, behind the
    /// others, what a query across the indexed images filters them with.
    func prepare(
        imageAt path: String,
        options: RuntimeCrossReferencePreparationOptions,
        reportProgress: @escaping @Sendable (RuntimeCrossReferencePreparationProgress) async -> Void
    ) async throws -> RuntimeCrossReferencePreparation {
        if let maximumConcurrentScans = options.maximumConcurrentScans {
            session.setMaximumConcurrentScans(maximumConcurrentScans)
        }
        session.setPreparedByteLimit(options.residentByteLimit)
        let indexedPaths = try await indexedImagePaths()
        let (analyzer, generation, imageIndices) = try currentAnalyzer(resolving: indexedPaths + [path])
        let imageIndex = try Self.indexedImageIndex(forPath: path, among: Set(indexedPaths.compactMap { imageIndices[$0] }), in: analyzer)
        let result = try await session.preparedImage(ofImageAt: imageIndex, generation: generation, isPrioritized: options.isPrioritized, evictsNothing: options.evictsNothing, reportProgress: reportProgress) { shouldContinue in
            Self.prepareImage(at: imageIndex, with: analyzer, shouldContinue: shouldContinue)
        }
        // Preparing the image kept its function table — unless it was read
        // ahead and not kept, and the session released what it read.
        if result.isKept || !options.evictsNothing {
            session.noteFunctionTables(ofImagesAt: [imageIndex], generation: generation)
        }
        session.preparePrefiltersIfNeeded(with: analyzer, generation: generation)
        return RuntimeCrossReferencePreparation(referenceCount: result.prepared.index.referenceCount, byteCount: result.prepared.byteCount, isKept: result.isKept)
    }

    /// Scans the image into an index, then reads the names a query shows
    /// what the index answers with — its functions', classes' and types' —
    /// telling `shouldContinue` how far it has come; `nil` when told to stop.
    ///
    /// The names are read here rather than by the first query that needs
    /// them, which they kept waiting: AppKit's take 0.3 s in a debug build.
    static func prepareImage(
        at imageIndex: Int,
        with analyzer: CrossReferenceAnalyzer,
        shouldContinue: @escaping (RuntimeCrossReferencePreparationProgress) -> Bool
    ) -> CrossReferencePreparedImage? {
        var functionCount = 0
        let index = analyzer.referenceIndex(ofImageAt: imageIndex) { scannedFunctionCount, reportedFunctionCount in
            functionCount = reportedFunctionCount
            return shouldContinue(RuntimeCrossReferencePreparationProgress(scannedFunctionCount: scannedFunctionCount, functionCount: reportedFunctionCount))
        }
        guard let index,
              shouldContinue(RuntimeCrossReferencePreparationProgress(scannedFunctionCount: functionCount, functionCount: functionCount, isReadingNames: true))
        else { return nil }
        analyzer.prepareNames(inImageAt: imageIndex)
        return CrossReferencePreparedImage(index: index, namingByteCount: analyzer.approximateByteCount(ofImageDataAt: imageIndex))
    }

    /// Sets the most bytes of prepared images the session keeps; zero drops
    /// them all.
    func setPreparedByteLimit(_ byteLimit: Int) {
        session.setPreparedByteLimit(byteLimit)
    }

    /// The bytes of prepared images the session keeps now, as their
    /// preparations estimated them: what a zero limit frees.
    var preparedByteCount: Int {
        session.preparedByteCount
    }

    // MARK: - Scanning

    /// Reads `candidates` for what `find` keeps, and gathers what `convert`
    /// makes of it, reporting after each image and stopping at the limit.
    ///
    /// When the options ask for prepared indexes, each image is read from its
    /// index — `findInIndex` — prepared now, ahead of those waiting, when it
    /// is not ready. Otherwise the images an earlier scan for `scanKey`
    /// covered come first, from the session, and the rest are scanned on the
    /// session's queue.
    private func scan(
        _ candidates: [Int],
        for scanKey: CrossReferenceScanKey,
        generation: Int,
        analyzer: CrossReferenceAnalyzer,
        options: RuntimeCrossReferenceQueryOptions,
        reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void,
        find: @escaping @Sendable (Int) -> [CodeReference],
        findInIndex: @escaping @Sendable (CodeReferenceIndex) -> [CodeReference],
        convert: @escaping @Sendable ([CodeReference]) -> [RuntimeCrossReference]
    ) async throws -> (result: RuntimeCrossReferenceQueryResult, cachedImageCount: Int) {
        if let maximumConcurrentScans = options.maximumConcurrentScans {
            session.setMaximumConcurrentScans(maximumConcurrentScans)
        }
        let usesPreparedIndexes = options.preparedIndexByteLimit != nil
        if let preparedIndexByteLimit = options.preparedIndexByteLimit {
            session.setPreparedByteLimit(preparedIndexByteLimit)
        }
        var collector = ReferenceCollector(totalImageCount: candidates.count, resultLimit: options.resultLimit)

        // What earlier scans for the same subject found is reported first, in
        // one event. Prepared indexes answer every subject and need none of it.
        let scanned = usesPreparedIndexes ? [:] : session.scannedReferences(for: scanKey, generation: generation)
        let remainingCandidates = candidates.filter { scanned[$0] == nil }
        let cachedImageIndices = candidates.filter { scanned[$0] != nil }
        if !cachedImageIndices.isEmpty {
            let cachedReferences = cachedImageIndices.map { imageIndex in
                (imageIndex: imageIndex, references: convert(scanned[imageIndex] ?? []))
            }
            let report = collector.add(cachedReferences)
            await reportProgress(report)
        }

        if !collector.isFull, !remainingCandidates.isEmpty {
            // As many images handed to the session's queue as it scans at
            // once: a cancelled query leaves no more than that to finish.
            let width = session.maximumConcurrentScans
            try await withThrowingTaskGroup(of: (Int, [CodeReference], [RuntimeCrossReference]).self) { group in
                var nextCandidate = remainingCandidates.makeIterator()
                func addNextScan() {
                    guard let imageIndex = nextCandidate.next() else { return }
                    group.addTask { [session] in
                        try Task.checkCancellation()
                        if usesPreparedIndexes {
                            let prepared = try await session.preparedImage(ofImageAt: imageIndex, generation: generation, isPrioritized: true) { shouldContinue in
                                Self.prepareImage(at: imageIndex, with: analyzer, shouldContinue: shouldContinue)
                            }.prepared
                            // Naming what the index answers needs the image's
                            // function table, kept with the image — unless the
                            // image was too large to keep.
                            analyzer.keepFunctionTable(ofImageAt: imageIndex)
                            let found = findInIndex(prepared.index)
                            return (imageIndex, found, convert(found))
                        }
                        let found = await session.sharedScan(of: scanKey, inImageAt: imageIndex, generation: generation) {
                            find(imageIndex)
                        }
                        return (imageIndex, found, convert(found))
                    }
                }
                for _ in 0 ..< width { addNextScan() }
                while let scan = try await group.next() {
                    try Task.checkCancellation()
                    let (imageIndex, found, converted) = scan
                    if usesPreparedIndexes {
                        session.noteFunctionTables(ofImagesAt: [imageIndex], generation: generation)
                    } else {
                        session.record(found, for: scanKey, inImageAt: imageIndex, generation: generation)
                    }
                    let report = collector.add([(imageIndex, converted)])
                    await reportProgress(report)
                    if collector.isFull {
                        group.cancelAll()
                        break
                    }
                    addNextScan()
                }
            }
        }
        return (collector.result, cachedImageIndices.count)
    }

    // MARK: - Subjects

    /// A subject, as the functions it names and the selectors that send to
    /// it.
    struct ResolvedSubject: Sendable {
        struct Function: Sendable {
            let function: CodeFunction
            let member: RuntimeMemberReference?

            /// The names the symbol table gives the function, which is what
            /// another image imports it by.
            var symbolNames: [String] {
                var names: [String] = []
                if case .symbol(let symbol)? = function.name { names.append(symbol) }
                names.append(contentsOf: function.foldedSymbolNames)
                return names
            }
        }

        var functions: [Function] = []
        /// The Objective-C methods among the functions: every send of their
        /// selectors is a possible call.
        var objectiveCMethods: [ObjectiveCMethodName] = []
        /// A selector asked about as such: every send of it is a call.
        var selector: String?

        var selectors: Set<String> {
            var selectors = Set(objectiveCMethods.map(\.selector))
            if let selector { selectors.insert(selector) }
            return selectors
        }

        /// What a scan keeps.
        var callerKeys: Set<CodeReferenceTable.Key> {
            var keys = Set<CodeReferenceTable.Key>()
            for function in functions {
                keys.insert(.function(function.function.location))
                // A stub whose slot could not be followed names its target
                // only by the symbol it imports.
                for symbolName in function.symbolNames {
                    keys.insert(.importedSymbol(symbolName))
                }
            }
            for selector in selectors {
                keys.insert(.selector(selector))
            }
            return keys
        }
    }

    private func resolve(_ subject: RuntimeCrossReferenceSubject, with analyzer: CrossReferenceAnalyzer) async throws -> ResolvedSubject {
        switch subject {
        case .function(let imagePath, let address):
            guard let imageIndex = Self.imageIndex(forPath: imagePath, in: analyzer) else {
                throw RuntimeCrossReferenceError.imageNotFound(path: imagePath)
            }
            guard let function = analyzer.function(containing: CodeLocation(imageIndex: imageIndex, address: address)) else {
                throw RuntimeCrossReferenceError.functionNotFound(imagePath: imagePath, address: address)
            }
            return ResolvedSubject(
                functions: [ResolvedSubject.Function(function: function, member: nil)],
                objectiveCMethods: ObjectiveCMethodName.all(of: function)
            )
        case .member(let member):
            return try await resolve(member, with: analyzer)
        case .selector(let selector):
            return ResolvedSubject(selector: selector)
        }
    }

    /// A member's functions: one for a method, one per accessor for a
    /// property or a variable, and one per overload — the member list does
    /// not tell overloads apart.
    private func resolve(_ member: RuntimeMemberReference, with analyzer: CrossReferenceAnalyzer) async throws -> ResolvedSubject {
        let notFound = RuntimeCrossReferenceError.memberNotFound(objectName: member.object.displayName, memberName: member.name)
        guard let imageIndex = Self.imageIndex(forPath: member.object.imagePath, in: analyzer) else {
            throw RuntimeCrossReferenceError.imageNotFound(path: member.object.imagePath)
        }
        let addresses = try await engine.memberAddresses(for: member.object, memberName: member.name)
            .filter { MemberAddressMatching.matches($0, member) }
        var resolved = ResolvedSubject()
        var seenLocations = Set<CodeLocation>()
        for memberAddress in addresses {
            guard let address = MemberAddressMatching.address(of: memberAddress),
                  let function = analyzer.function(containing: CodeLocation(imageIndex: imageIndex, address: address)),
                  seenLocations.insert(function.location).inserted
            else { continue }
            resolved.functions.append(ResolvedSubject.Function(function: function, member: member))
            // The member list names an Objective-C method even when the
            // symbol table does not.
            if let method = ObjectiveCMethodName(symbol: memberAddress.symbolName) {
                resolved.objectiveCMethods.append(method)
            }
        }
        guard !resolved.functions.isEmpty else { throw notFound }
        return resolved
    }

    /// The analyzer's index for an image path: an install name for a shared
    /// cache image, and for any other a path whose symbolic links resolve to
    /// the image's — or, for an image the process has loaded, any path dyld
    /// opens it by.
    static func imageIndex(forPath path: String, in analyzer: CrossReferenceAnalyzer) -> Int? {
        if let imageIndex = analyzer.imageIndex(forPath: path) { return imageIndex }
        let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if let imageIndex = analyzer.imageIndex(forPath: resolvedPath) { return imageIndex }
        if let imageIndex = analyzer.imagePaths.firstIndex(where: { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == resolvedPath }) {
            return imageIndex
        }
        // `Foundation.framework/Foundation` links to `Versions/C/Foundation`,
        // a file only the shared cache holds, so the file system cannot
        // resolve it — and an engine that loaded the framework by that path
        // names its objects' image by it. dyld resolves it against the cache.
        return loadedImagePath(openedBy: path).flatMap(analyzer.imageIndex(forPath:))
    }

    /// The name dyld lists a loaded image under, for a path that opens it;
    /// `nil` when the path opens no image the process has loaded.
    static func loadedImagePath(openedBy path: String) -> String? {
        guard let handle = dlopen(path, RTLD_NOLOAD | RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        for imageIndex in 0 ..< _dyld_image_count() {
            guard let imageName = _dyld_get_image_name(imageIndex),
                  let imageHandle = dlopen(imageName, RTLD_NOLOAD | RTLD_LAZY)
            else { continue }
            dlclose(imageHandle)
            if imageHandle == handle {
                return String(cString: imageName)
            }
        }
        return nil
    }

    /// Whether a converted reference survives
    /// ``RuntimeCrossReferenceQueryOptions/receiverClassName``.
    static func receiverMatches(_ reference: RuntimeCrossReference, options: RuntimeCrossReferenceQueryOptions) -> Bool {
        guard let wantedClassName = options.receiverClassName,
              case .selector(_, let receiverClassName?) = reference.target
        else { return true }
        return receiverClassName == wantedClassName
    }
}

// MARK: - Callers

/// Turns what a scan kept into callers of one subject: decides each
/// reference's precision and drops the sends that cannot reach it.
private struct CallerMatcher: Sendable {
    let subject: CrossReferenceQuery.ResolvedSubject
    let subjectFunctionsByLocation: [CodeLocation: RuntimeFunctionReference]
    let options: RuntimeCrossReferenceQueryOptions

    func callerReferences(from references: [CodeReference], analyzer: CrossReferenceAnalyzer) -> [RuntimeCrossReference] {
        guard !references.isEmpty else { return [] }
        let referencingFunctions = analyzer.functions(containing: references.map(\.function))
        var builder = FunctionReferenceBuilder(analyzer: analyzer)
        var referencingReferences: [CodeLocation: RuntimeFunctionReference] = [:]
        var converted: [RuntimeCrossReference] = []
        for reference in references {
            let referencingFunction = referencingFunctions[reference.function]
            let referencingReference: RuntimeFunctionReference
            if let known = referencingReferences[reference.function] {
                referencingReference = known
            } else {
                referencingReference = referencingFunction.map { builder.reference(for: $0) } ?? builder.unnamedReference(at: reference.function)
                referencingReferences[reference.function] = referencingReference
            }
            guard let callerReference = callerReference(
                reference,
                referencingFunction: referencingReference,
                sendingMethods: ObjectiveCMethodName.all(of: referencingFunction)
            ) else { continue }
            if CrossReferenceQuery.receiverMatches(callerReference, options: options) {
                converted.append(callerReference)
            }
        }
        return converted
    }

    private func callerReference(
        _ reference: CodeReference,
        referencingFunction: RuntimeFunctionReference,
        sendingMethods: [ObjectiveCMethodName]
    ) -> RuntimeCrossReference? {
        let branchKind: RuntimeCrossReferenceKind = reference.kind == .tailCall ? .tailCall : .call
        let kind: RuntimeCrossReferenceKind
        let target: RuntimeCrossReferenceTarget
        let precision: RuntimeCrossReferencePrecision
        switch reference.target {
        case .function(let location):
            guard let subjectFunction = subjectFunctionsByLocation[location] else { return nil }
            kind = branchKind
            precision = .exact
            target = .function(subjectFunction)
        case .importedSymbol(let name):
            kind = branchKind
            precision = .exact
            target = .importedSymbol(name: name)
        case .messageSend(let selector, let receiver):
            guard let sendPrecision = matchPrecision(ofSend: selector, receiver: receiver, isSuperSend: false, sendingMethods: sendingMethods) else { return nil }
            kind = .messageSend
            precision = sendPrecision
            target = .selector(name: selector, receiverClassName: ObjectiveCSendMatching.receiverClassName(of: receiver, isSuperSend: false, from: sendingMethods))
        case .superMessageSend(let selector, _):
            guard let sendPrecision = matchPrecision(ofSend: selector, receiver: .unknown, isSuperSend: true, sendingMethods: sendingMethods) else { return nil }
            kind = .superMessageSend
            precision = sendPrecision
            target = .selector(name: selector, receiverClassName: nil)
        case .objectiveCClass, .swiftType, .swiftTypeName, .indirect, .unrecognized,
             .objectiveCInstanceVariable, .cString, .constantString:
            // Never filed under a caller key.
            return nil
        case .selector:
            // Filed under the selector's key beside its sends, but a
            // selector handed on rather than sent is not shown yet
            // (MachOSwiftSection proposal cross-reference-recall-gaps).
            return nil
        case .dataObject, .objectiveCProtocol, .swiftProtocol:
            // Only a query for data objects or protocols reports these: no
            // table or index holds one.
            return nil
        }
        return RuntimeCrossReference(
            referencingFunction: referencingFunction,
            instructionAddress: reference.instructionAddress,
            kind: kind,
            target: target,
            precision: precision,
            isRuntimeHelperCall: reference.isRuntimeHelperCall
        )
    }

    /// A send of a selector asked about as such is exactly what was asked
    /// for; a send to a method is weighed against the receiver.
    private func matchPrecision(ofSend selector: String, receiver: ReceiverClassHint, isSuperSend: Bool, sendingMethods: [ObjectiveCMethodName]) -> RuntimeCrossReferencePrecision? {
        if subject.selector == selector { return .exact }
        var best: RuntimeCrossReferencePrecision?
        for method in subject.objectiveCMethods where method.selector == selector {
            switch ObjectiveCSendMatching.precision(ofSendWith: receiver, isSuperSend: isSuperSend, from: sendingMethods, to: method) {
            case .exact?:
                return .exact
            case let other?:
                best = other
            case nil:
                continue
            }
        }
        return best
    }
}

/// Gathers a scan's references as images finish, and stops at the limit.
private struct ReferenceCollector {
    let totalImageCount: Int
    let resultLimit: Int?
    private var chunks: [(imageIndex: Int, references: [RuntimeCrossReference])] = []
    private var referenceCount = 0
    private var scannedImageCount = 0
    private(set) var isFull = false

    init(totalImageCount: Int, resultLimit: Int?) {
        self.totalImageCount = totalImageCount
        self.resultLimit = resultLimit
    }

    /// Adds what some images held and returns the report for them — cut at
    /// the limit, so the reports add up to exactly the result.
    mutating func add(_ imageReferences: [(imageIndex: Int, references: [RuntimeCrossReference])]) -> RuntimeCrossReferenceQueryProgress {
        var reported: [RuntimeCrossReference] = []
        for (imageIndex, references) in imageReferences {
            scannedImageCount += 1
            var kept = references
            if let resultLimit {
                let room = max(0, resultLimit - referenceCount)
                if kept.count >= room {
                    if kept.count > room || scannedImageCount < totalImageCount { isFull = true }
                    kept = Array(kept.prefix(room))
                }
            }
            referenceCount += kept.count
            chunks.append((imageIndex, kept))
            reported.append(contentsOf: kept)
        }
        return RuntimeCrossReferenceQueryProgress(scannedImageCount: scannedImageCount, totalImageCount: totalImageCount, references: reported)
    }

    var result: RuntimeCrossReferenceQueryResult {
        let references = chunks.sorted { $0.imageIndex < $1.imageIndex }.flatMap { chunk in
            chunk.references.sorted { $0.instructionAddress < $1.instructionAddress }
        }
        return RuntimeCrossReferenceQueryResult(references: references, isComplete: !isFull && scannedImageCount == totalImageCount)
    }
}

// MARK: - Type references

/// Turns what a type references scan kept into references to the type.
private enum TypeReferenceConversion {
    static func references(from references: [CodeReference], to target: RuntimeCrossReferenceTarget, analyzer: CrossReferenceAnalyzer) -> [RuntimeCrossReference] {
        guard !references.isEmpty else { return [] }
        let referencingFunctions = analyzer.functions(containing: references.map(\.function))
        var builder = FunctionReferenceBuilder(analyzer: analyzer)
        var referencingReferences: [CodeLocation: RuntimeFunctionReference] = [:]
        return references.map { reference in
            let referencingReference: RuntimeFunctionReference
            if let known = referencingReferences[reference.function] {
                referencingReference = known
            } else {
                referencingReference = referencingFunctions[reference.function].map { builder.reference(for: $0) } ?? builder.unnamedReference(at: reference.function)
                referencingReferences[reference.function] = referencingReference
            }
            return RuntimeCrossReference(
                referencingFunction: referencingReference,
                instructionAddress: reference.instructionAddress,
                kind: .typeReference,
                target: target,
                precision: .exact,
                isRuntimeHelperCall: reference.isRuntimeHelperCall
            )
        }
    }
}

// MARK: - Members

extension RuntimeCrossReferenceSubject {
    /// The image the subject's code is in; none for a selector, which any
    /// image may send.
    fileprivate var imagePath: String? {
        switch self {
        case .function(let imagePath, _):
            imagePath
        case .member(let member):
            member.object.imagePath
        case .selector:
            nil
        }
    }
}

// MARK: - Logging

@Loggable(.private)
private enum CrossReferenceQueryLog {
    static func answered(_ query: String, candidateCount: Int, cachedCount: Int, referenceCount: Int, isComplete: Bool, elapsed: TimeInterval) {
        #log(.debug, "\(query, privacy: .public) query scanned \(candidateCount, privacy: .public) candidate images (\(cachedCount, privacy: .public) from earlier scans), found \(referenceCount, privacy: .public) references\(isComplete ? "" : " before stopping at the limit", privacy: .public) in \(Int(elapsed * 1000), privacy: .public) ms")
    }
}

// MARK: - Addresses and symbols

extension CrossReferenceQuery {
    /// What each address is, in the order asked.
    func symbolicate(_ addresses: [UInt64], inImageAt imagePath: String?) throws -> [RuntimeAddressSymbolication] {
        let (analyzer, _, imageIndices) = try currentAnalyzer(resolving: [imagePath].compactMap { $0 })
        let imageIndex: Int? = try imagePath.map { path in
            guard let imageIndex = imageIndices[path] else { throw RuntimeCrossReferenceError.imageNotFound(path: path) }
            return imageIndex
        }
        var builder = FunctionReferenceBuilder(analyzer: analyzer)
        return addresses.map { address in
            Self.symbolication(analyzer.symbolication(of: address, inImageAt: imageIndex), analyzer: analyzer, builder: &builder)
        }
    }

    /// Where the process's images define a symbol of that name.
    func locations(ofSymbolNamed name: String) throws -> [RuntimeSymbolLocation] {
        let (analyzer, _, _) = try currentAnalyzer(resolving: [])
        return analyzer.locations(ofSymbolNamed: name, among: 0 ..< analyzer.imageCount).map { location in
            RuntimeSymbolLocation(imagePath: analyzer.imagePaths[location.imageIndex], address: location.address)
        }
    }

    static func symbolication(
        _ symbolication: AddressSymbolication,
        analyzer: CrossReferenceAnalyzer,
        builder: inout FunctionReferenceBuilder
    ) -> RuntimeAddressSymbolication {
        func make(_ kind: RuntimeAddressSymbolication.Kind, function: RuntimeFunctionReference? = nil, offset: UInt64? = nil, hops: [UInt64] = [], target: RuntimeCrossReferenceTarget? = nil, slotKind: String? = nil, summary: String) -> RuntimeAddressSymbolication {
            RuntimeAddressSymbolication(
                address: symbolication.address,
                imagePath: symbolication.imagePath,
                segmentName: symbolication.segmentName,
                sectionName: symbolication.sectionName,
                kind: kind,
                function: function,
                offset: offset,
                hops: hops,
                target: target,
                slotKind: slotKind,
                summary: summary
            )
        }
        switch symbolication.meaning {
        case .function(let start, _, let offset):
            let function = analyzer.function(containing: start).map { builder.reference(for: $0) } ?? builder.unnamedReference(at: start)
            return make(.function, function: function, offset: offset, summary: Self.text(of: function) + Self.offsetText(offset))
        case .stub(let hops, let target):
            let (wireTarget, targetText) = Self.target(target, analyzer: analyzer, builder: &builder)
            return make(.stub, hops: hops, target: wireTarget, summary: "stub -> \(targetText)")
        case .pointerSlot(let kind, let target):
            let (wireTarget, targetText) = Self.target(target, analyzer: analyzer, builder: &builder)
            let slotKind = Self.name(of: kind)
            return make(.pointerSlot, target: wireTarget, slotKind: slotKind, summary: "\(slotKind) slot -> \(targetText)")
        case .cString(let characters):
            return make(.cString, summary: Self.quoted(characters))
        case .constantString(let characters):
            return make(.constantString, summary: "@" + Self.quoted(characters))
        case .symbol(let name, let offset):
            let baseSummary = name + Self.offsetText(offset)
            let summary = symbolication.structure.map { baseSummary + ", " + Self.structureText($0, at: symbolication.address) } ?? baseSummary
            return make(.symbol, offset: offset, summary: summary)
        case .data:
            let summary: String
            if let structure = symbolication.structure {
                summary = Self.structureText(structure, at: symbolication.address)
            } else {
                summary = "data" + Self.nearbySymbolHint(symbolication.nearestSymbolBefore)
            }
            return make(.data, summary: summary)
        case .unmapped:
            return make(.unmapped, summary: "unmapped")
        }
    }

    /// A structure the address lies in — an Objective-C literal, a UTF-16
    /// string, a key path pattern, a global block — as one line, with how far
    /// into it the address lies when past its start.
    private static func structureText(_ structure: DataStructure, at address: UInt64) -> String {
        let into = address == structure.address ? "" : "+0x\(String(address &- structure.address, radix: 16)) into "
        return into + structure.summary
    }

    /// The nearest symbol before unnamed data, labelled as a hint rather than
    /// a name.
    private static func nearbySymbolHint(_ nearestSymbolBefore: NearbySymbol?) -> String {
        guard let nearestSymbolBefore else { return "" }
        return " (nearest symbol before it: \(nearestSymbolBefore.name)+0x\(String(nearestSymbolBefore.offset, radix: 16)))"
    }

    /// A target as the wire has it, when it has one, and in words.
    private static func target(_ target: CodeReferenceTarget, analyzer: CrossReferenceAnalyzer, builder: inout FunctionReferenceBuilder) -> (RuntimeCrossReferenceTarget?, String) {
        switch target {
        case .function(let location):
            let function = analyzer.function(containing: location).flatMap { $0.location == location ? builder.reference(for: $0) : nil }
                ?? builder.unnamedReference(at: location)
            return (.function(function), Self.text(of: function))
        case .importedSymbol(let name):
            return (.importedSymbol(name: name), "\(name) (imported)")
        case .messageSend(let selector, let receiver):
            let receiverClassName: String?
            let receiverDescription: String
            switch receiver {
            case .classLiteral(let className):
                receiverClassName = className
                receiverDescription = " to \(className)"
            case .instance(kindOf: let className):
                receiverClassName = className
                receiverDescription = " to \(className) instance"
            case .classObject(kindOf: let className):
                receiverClassName = className
                receiverDescription = " to \(className) class object"
            case .methodReceiver:
                receiverClassName = nil
                receiverDescription = " to self"
            case .unknown:
                receiverClassName = nil
                receiverDescription = ""
            }
            return (.selector(name: selector, receiverClassName: receiverClassName), "send \(selector)" + receiverDescription)
        case .superMessageSend(let selector, _):
            return (.selector(name: selector, receiverClassName: nil), "send super \(selector)")
        case .selector(let selector):
            return (.selector(name: selector, receiverClassName: nil), "selector \(selector)")
        case .objectiveCClass(let name, _):
            let displayName = CrossReferenceNaming.displayName(forClassName: name)
            return (.type(name: displayName, object: nil), "class \(displayName)")
        case .swiftType(let descriptor):
            guard let key = analyzer.swiftTypeIdentity(ofDescriptorAt: descriptor)?.key else { return (nil, "type at 0x\(String(descriptor.address, radix: 16))") }
            let displayName = CrossReferenceNaming.displayName(forTypeKey: key)
            return (.type(name: displayName, object: nil), "type \(displayName)")
        case .swiftTypeName:
            return (nil, "a mangled type name")
        case .objectiveCInstanceVariable(let className, let name):
            return (nil, "ivar \(className).\(name)")
        case .cString(let characters):
            return (nil, Self.quoted(characters))
        case .constantString(let characters):
            return (nil, "@" + Self.quoted(characters))
        case .dataObject(let start, let offset):
            let offsetText = offset.map(Self.offsetText) ?? "+?"
            return (nil, "data at 0x\(String(start.address, radix: 16))" + offsetText)
        case .objectiveCProtocol(let name):
            return (nil, "protocol \(name)")
        case .swiftProtocol(let descriptor):
            return (nil, "protocol at 0x\(String(descriptor.address, radix: 16))")
        case .indirect(let evidence):
            return (.indirect(tableOffset: evidence.tableOffset, pointerAuthenticationConstant: evidence.pointerAuthenticationConstant), "indirect")
        case .unrecognized(let address):
            return (.unrecognizedCode(address: address), "unrecognized 0x\(String(address, radix: 16))")
        }
    }

    private static func text(of function: RuntimeFunctionReference) -> String {
        function.displayName ?? function.symbolName ?? "0x\(String(function.address, radix: 16))"
    }

    private static func offsetText(_ offset: UInt64) -> String {
        offset == 0 ? "" : "+0x\(String(offset, radix: 16))"
    }

    private static func name(of slotKind: AddressSymbolication.PointerSlotKind) -> String {
        switch slotKind {
        case .globalOffsetTable: "globalOffsetTable"
        case .selectorReference: "selectorReference"
        case .classReference: "classReference"
        case .superclassReference: "superclassReference"
        case .protocolReference: "protocolReference"
        case .instanceVariableOffset: "instanceVariableOffset"
        }
    }

    private static func quoted(_ characters: String) -> String {
        "\"" + characters.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }
}

// MARK: - Functions and disassembly

extension CrossReferenceQuery {
    /// The functions of the image at `imagePath`, in address order, named as
    /// swift-disassembler's annotated disassembly names them: the contexts of the functions
    /// nothing names are found only when one of them is listed, since that
    /// takes a scan of the whole image's code.
    func functions(inImageAt imagePath: String, options: RuntimeFunctionListOptions) async throws -> RuntimeFunctionList {
        let (analyzer, generation, imageIndices) = try currentAnalyzer(resolving: [imagePath])
        guard let imageIndex = imageIndices[imagePath] else { throw RuntimeCrossReferenceError.imageNotFound(path: imagePath) }
        let list = try await session.perform {
            Self.functionList(ofImageAt: imageIndex, imagePath: imagePath, options: options, analyzer: analyzer)
        }
        session.noteFunctionTables(ofImagesAt: [imageIndex], generation: generation)
        return list
    }

    private static func functionList(ofImageAt imageIndex: Int, imagePath: String, options: RuntimeFunctionListOptions, analyzer: CrossReferenceAnalyzer) -> RuntimeFunctionList {
        var selected: [(function: CodeFunction, displayName: String?)] = []
        for function in analyzer.functions(inImageAt: imageIndex) {
            if options.listsOnlyUnnamedFunctions, function.name != nil { continue }
            // Names are spelled only when the filter reads them; the rest
            // are spelled once the limit has cut the list.
            guard let displayNameSubstring = options.displayNameSubstring else {
                selected.append((function, nil))
                continue
            }
            guard let displayName = function.name?.displayName(), displayName.contains(displayNameSubstring) else { continue }
            selected.append((function, displayName))
        }
        let matchedCount = selected.count
        let isComplete = options.resultLimit.map { matchedCount <= $0 } ?? true
        if let resultLimit = options.resultLimit, !isComplete {
            selected = Array(selected.prefix(max(0, resultLimit)))
        }

        let contexts = selected.contains { $0.function.name == nil } ? analyzer.unnamedFunctionContexts(inImageAt: imageIndex) : [:]
        let rows = selected.map { function, displayName in
            RuntimeFunctionRow(function, imagePath: imagePath, displayName: displayName, context: Self.context(of: function, in: contexts))
        }
        return RuntimeFunctionList(functions: rows, matchedCount: matchedCount, isComplete: isComplete)
    }

    /// One function of the image at `imagePath`, decoded and annotated by
    /// swift-disassembler's `FunctionDisassembly.annotatedText` — in its
    /// compact style when `style` is ``RuntimeDisassemblyTextStyle/compact``.
    func disassembly(
        of selector: RuntimeFunctionSelector,
        inImageAt imagePath: String,
        style: RuntimeDisassemblyTextStyle = .aligned
    ) async throws -> RuntimeFunctionDisassembly {
        let (analyzer, generation, imageIndices) = try currentAnalyzer(resolving: [imagePath])
        guard let imageIndex = imageIndices[imagePath] else { throw RuntimeCrossReferenceError.imageNotFound(path: imagePath) }
        do {
            let (disassembly, namedImageIndices) = try await session.perform {
                let function = try Self.function(selectedBy: selector, inImageAt: imageIndex, imagePath: imagePath, analyzer: analyzer)
                let contexts = function.name == nil ? analyzer.unnamedFunctionContexts(inImageAt: imageIndex) : [:]
                let context = Self.context(of: function, in: contexts)
                let functionDisassembly = try analyzer.disassembly(of: function, context: context)
                let disassembly = RuntimeFunctionDisassembly(
                    function: RuntimeFunctionRow(function, imagePath: imagePath, context: context),
                    text: functionDisassembly.annotatedText(style: Self.annotatedTextStyle(for: style), context: context)
                )
                return (disassembly, Self.imageIndices(namedFunctionsIn: functionDisassembly))
            }
            session.noteFunctionTables(ofImagesAt: namedImageIndices.union([imageIndex]), generation: generation)
            return disassembly
        } catch {
            // Looking for the function built the image's table whether one
            // was found or not, and the library throws before it names a
            // function in another image: a name tried again and again must
            // not keep a table outside the budget each time.
            session.noteFunctionTables(ofImagesAt: [imageIndex], generation: generation)
            throw error
        }
    }

    /// The library's style for the engine's: the engine keeps its own type,
    /// which crosses the wire and names no type of the library.
    private static func annotatedTextStyle(for style: RuntimeDisassemblyTextStyle) -> FunctionDisassembly.AnnotatedTextStyle {
        switch style {
        case .aligned:
            .aligned
        case .compact:
            .compact
        }
    }

    /// The images whose function tables symbolicating `disassembly` built:
    /// those of the functions its operand addresses and loaded pointers land
    /// in, of its jump tables' owning functions, and of the functions its
    /// references, stubs and pointer slots lead to.
    private static func imageIndices(namedFunctionsIn disassembly: FunctionDisassembly) -> Set<Int> {
        var imageIndices = Set(disassembly.referencedFunctions.keys.map(\.imageIndex))
        for jumpTable in disassembly.jumpTables {
            imageIndices.insert(jumpTable.function.location.imageIndex)
        }
        func insert(_ target: CodeReferenceTarget) {
            if case .function(let location) = target { imageIndices.insert(location.imageIndex) }
        }
        func insert(_ meaning: AddressSymbolication.Meaning) {
            switch meaning {
            case .function(let start, _, _):
                imageIndices.insert(start.imageIndex)
            case .stub(_, let target), .pointerSlot(_, let target):
                insert(target)
            default:
                break
            }
        }
        for instruction in disassembly.instructions {
            instruction.references.forEach { insert($0.target) }
            for loadedValue in instruction.loadedValues {
                if case .pointer(let symbolication) = loadedValue.content {
                    insert(symbolication.meaning)
                }
            }
            guard let operandAddress = instruction.operandAddress else { continue }
            if let function = operandAddress.function {
                imageIndices.insert(function.location.imageIndex)
            }
            insert(operandAddress.symbolication.meaning)
        }
        return imageIndices
    }

    /// The function an address lies in, or the one a name — as the image
    /// spells it, or as it prints demangled — names alone.
    private static func function(selectedBy selector: RuntimeFunctionSelector, inImageAt imageIndex: Int, imagePath: String, analyzer: CrossReferenceAnalyzer) throws -> CodeFunction {
        switch selector {
        case .address(let address):
            guard let function = analyzer.function(containing: CodeLocation(imageIndex: imageIndex, address: address)) else {
                throw RuntimeCrossReferenceError.functionNotFound(imagePath: imagePath, address: address)
            }
            return function
        case .name(let name):
            // An Objective-C method's name prints as it is spelled, and no
            // demangled Swift name starts as one does.
            let looksForDemangledName = !name.hasPrefix("-[") && !name.hasPrefix("+[")
            let matches = analyzer.functions(inImageAt: imageIndex).filter { function in
                guard let functionName = function.name else { return false }
                if functionName.spelling == name { return true }
                return looksForDemangledName && functionName.displayName() == name
            }
            guard let function = matches.first else {
                throw RuntimeCrossReferenceError.functionNameNotFound(name: name, imagePath: imagePath)
            }
            guard matches.count == 1 else {
                throw RuntimeCrossReferenceError.ambiguousFunctionName(name: name, imagePath: imagePath, addresses: matches.map(\.location.address))
            }
            return function
        }
    }

    /// A function nothing names has a context, empty when nothing was
    /// found; a named one has none.
    private static func context(of function: CodeFunction, in contexts: [CodeLocation: UnnamedFunctionContext]) -> UnnamedFunctionContext? {
        guard function.name == nil else { return nil }
        return contexts[function.location] ?? UnnamedFunctionContext(callers: [], addressTakers: [])
    }
}
#endif
