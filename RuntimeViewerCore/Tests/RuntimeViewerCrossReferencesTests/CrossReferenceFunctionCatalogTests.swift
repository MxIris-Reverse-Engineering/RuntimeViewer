// The analysis is compiled with the SwiftDisassembler trait only.
#if SwiftDisassembler && arch(arm64)
import Testing
import Foundation
import RuntimeViewerCore
import CrossReferenceAnalysis
@testable import RuntimeViewerCrossReferences

/// The function list, and how an address is put in words, against the images
/// this process maps — the same code the engine's process reads in the app.
/// What the command adds is the context of a function nothing names and the
/// trip to the engine's process, so every expectation is swift-disassembler's
/// answer for the same image, never text written down here.
///
/// Whatever spells every name of an image or scans its whole code reads
/// `libswift_Concurrency`, about three thousand functions: Foundation's
/// tens of thousands keep a core busy for minutes in a debug build, and
/// the preparation suites' deadlines run out beside it.
@Suite("Function list")
struct CrossReferenceFunctionCatalogTests {
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
    private static let libobjcPath = "/usr/lib/libobjc.A.dylib"
    private static let concurrencyPath = "/usr/lib/swift/libswift_Concurrency.dylib"
    private static let attributeGraphPath = "/System/Library/PrivateFrameworks/AttributeGraph.framework/Versions/A/AttributeGraph"

    /// Built once: an analyzer is a snapshot, and these tests only read it.
    private static let analyzer = CrossReferenceAnalyzer()!

    private static func imageIndex(ofImageAt path: String) throws -> Int {
        try #require(CrossReferenceQuery.imageIndex(forPath: path, in: analyzer))
    }

    private static func makeEngine(_ name: String) -> RuntimeEngine {
        RuntimeEngine(source: .local, engineID: "test-cross-reference-\(name)")
    }

    private static func makeQuery() -> CrossReferenceQuery {
        CrossReferenceQuery(engine: makeEngine("function-catalog-query"), session: CrossReferenceSession()) { analyzer.imagePaths }
    }

    // MARK: - Function list

    @Test("An image's functions are listed in address order, each with its size, its name and where the name came from")
    func functionsAreListedInAddressOrder() async throws {
        let expected = Self.analyzer.functions(inImageAt: try Self.imageIndex(ofImageAt: Self.libobjcPath))
        let list = try await Self.makeEngine("functions").functions(inImageAt: Self.libobjcPath)

        #expect(list.isComplete)
        #expect(list.matchedCount == expected.count)
        #expect(list.functions.map(\.address) == expected.map { "0x" + String($0.location.address, radix: 16) })
        #expect(list.functions.map(\.size) == expected.map(\.size))
        #expect(list.functions.allSatisfy { $0.imagePath == Self.libobjcPath && $0.imageName == "libobjc.A" })

        let storeStrong = try #require(list.functions.first { $0.name == "_objc_storeStrong" })
        #expect(storeStrong.nameSource == "symbol")
        // swift-disassembler's spelling: a C symbol keeps its underscore.
        #expect(storeStrong.displayName == "_objc_storeStrong")
        #expect(storeStrong.context == nil)
    }

    @Test("Only the functions nothing names, each headed with who calls it and where its address is taken, cut at the limit")
    func unnamedFunctionsCarryTheirContexts() async throws {
        let imageIndex = try Self.imageIndex(ofImageAt: Self.concurrencyPath)
        let unnamed = Self.analyzer.functions(inImageAt: imageIndex).filter { $0.name == nil }
        let contexts = Self.analyzer.unnamedFunctionContexts(inImageAt: imageIndex)
        try #require(unnamed.count > 5)

        let list = try await Self.makeEngine("unnamed-functions").functions(
            inImageAt: Self.concurrencyPath,
            options: RuntimeFunctionListOptions(listsOnlyUnnamedFunctions: true, resultLimit: 5)
        )

        #expect(!list.isComplete)
        #expect(list.matchedCount == unnamed.count)
        #expect(list.functions.count == 5)
        for (row, function) in zip(list.functions, unnamed) {
            #expect(row.address == "0x" + String(function.location.address, radix: 16))
            #expect(row.name == nil && row.nameSource == nil && row.displayName == nil)
            let context = try #require(row.context)
            let expected = contexts[function.location] ?? UnnamedFunctionContext(callers: [], addressTakers: [])
            #expect(context.summary == expected.summary())
            #expect(context.callers.map(\.address) == expected.callers.map { "0x" + String($0.location.address, radix: 16) })
            #expect(context.addressTakers.map(\.name) == expected.addressTakers.map { $0.name?.displayName() })
        }
    }

    @Test("A display name filter keeps the named functions whose printed name contains the text")
    func displayNameFilterMatchesThePrintedName() async throws {
        let list = try await Self.makeEngine("matching-functions").functions(
            inImageAt: Self.libobjcPath,
            options: RuntimeFunctionListOptions(displayNameSubstring: "objc_store")
        )

        #expect(list.isComplete)
        #expect(!list.functions.isEmpty)
        #expect(list.functions.count == list.matchedCount)
        #expect(list.functions.allSatisfy { $0.displayName?.contains("objc_store") == true })
        #expect(list.functions.contains { $0.displayName == "_objc_storeStrong" })
    }

    @Test("A function list counts the image whose table it built, which is let go past the limit")
    func functionListCountsItsImage() async throws {
        let session = CrossReferenceSession(maximumConcurrentScans: 1, preparesPrefilters: false, imagesOutsideSharedCache: { [] })
        let query = CrossReferenceQuery(engine: Self.makeEngine("function-list-counts-table"), session: session) { [Self.libobjcPath] }
        _ = try await query.functions(inImageAt: Self.libobjcPath, options: RuntimeFunctionListOptions(resultLimit: 1))
        let (analyzer, generation) = try session.currentAnalyzer()
        let libobjc = try #require(CrossReferenceQuery.imageIndex(forPath: Self.libobjcPath, in: analyzer))
        try #require(analyzer.approximateByteCount(ofImageDataAt: libobjc) > 0)

        // Exactly the limit of other images: only libobjc's table, counted,
        // takes the count past it.
        let otherImages = analyzer.images.indices.filter { $0 != libobjc }.prefix(CrossReferenceSession.functionTableImageLimit)
        session.noteFunctionTables(ofImagesAt: otherImages, generation: generation)

        #expect(analyzer.approximateByteCount(ofImageDataAt: libobjc) == 0, "libobjc kept its table")
    }

    @Test("Listing the functions of an image nothing maps is an error")
    func functionsOfAnUnmappedImageAreAnError() async throws {
        await #expect(throws: RuntimeCrossReferenceError.imageNotFound(path: "/nowhere/libNothing.dylib")) {
            try await Self.makeQuery().functions(inImageAt: "/nowhere/libNothing.dylib", options: RuntimeFunctionListOptions())
        }
    }

    // MARK: - Names and addresses in words

    @Test("A Swift runtime helper recognized by code shape reports nameSource shape and Swift language")
    func swiftRuntimeHelperFunctionsUseShapeSource() throws {
        let imageIndex = try Self.imageIndex(ofImageAt: Self.attributeGraphPath)
        let function = try #require(Self.analyzer.functions(inImageAt: imageIndex).first(where: {
            if case .swiftRuntimeHelper? = $0.name { return true }
            return false
        }), "expected at least one shape-named Swift runtime helper in \(Self.attributeGraphPath)")
        guard case .swiftRuntimeHelper(let helper)? = function.name else {
            Issue.record("expected .swiftRuntimeHelper name")
            return
        }

        let row = RuntimeFunctionRow(function, imagePath: Self.attributeGraphPath, context: nil)
        #expect(row.name == helper.roleName)
        #expect(row.nameSource == "shape")
        #expect(row.displayName == helper.roleName)

        var builder = FunctionReferenceBuilder(analyzer: Self.analyzer)
        let reference = builder.reference(for: function)
        #expect(reference.symbolName == nil)
        #expect(reference.displayName == helper.roleName)
        #expect(reference.member == nil)
        #expect(reference.language == .swift)
        #expect(ObjectiveCMethodName.all(of: function).isEmpty)
    }

    @Test("Symbolication preserves data structure summaries, nearby symbol hints and inferred send receivers")
    func symbolicationPreservesStructuresAndNearbySymbolHints() {
        var builder = FunctionReferenceBuilder(analyzer: Self.analyzer)

        let keyPathAtStart = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x1000,
                imagePath: Self.foundationPath,
                segmentName: "__DATA_CONST",
                sectionName: "__const",
                meaning: .data,
                structure: DataStructure(kind: .keyPath, address: 0x1000, summary: #"keypath \Root.value"#)
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(keyPathAtStart.kind == .data)
        #expect(keyPathAtStart.summary == #"keypath \Root.value"#)

        let keyPathInterior = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x1008,
                imagePath: Self.foundationPath,
                segmentName: "__DATA_CONST",
                sectionName: "__const",
                meaning: .data,
                structure: DataStructure(kind: .keyPath, address: 0x1000, summary: #"keypath \Root.value"#)
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(keyPathInterior.kind == .data)
        #expect(keyPathInterior.summary == #"+0x8 into keypath \Root.value"#)

        let globalBlock = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x2000,
                imagePath: Self.foundationPath,
                segmentName: "__DATA_CONST",
                sectionName: "__const",
                meaning: .symbol(name: "___block_literal_global.1", offset: 0),
                structure: DataStructure(kind: .blockLiteral, address: 0x2000, summary: "global block -> ___invoke")
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(globalBlock.kind == .symbol)
        #expect(globalBlock.summary == "___block_literal_global.1, global block -> ___invoke")

        let unnamedDataWithHint = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x3010,
                imagePath: Self.foundationPath,
                segmentName: "__DATA",
                sectionName: "__data",
                meaning: .data,
                nearestSymbolBefore: NearbySymbol(name: "_gTable", offset: 0x10)
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(unnamedDataWithHint.kind == .data)
        #expect(unnamedDataWithHint.summary == "data (nearest symbol before it: _gTable+0x10)")

        let bareData = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x4000,
                imagePath: Self.foundationPath,
                segmentName: "__DATA",
                sectionName: "__data",
                meaning: .data
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(bareData.kind == .data)
        #expect(bareData.summary == "data")

        let inferredSendSlot = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x5000,
                imagePath: Self.foundationPath,
                segmentName: "__DATA_CONST",
                sectionName: "__got",
                meaning: .pointerSlot(.globalOffsetTable, target: .messageSend(selector: "isFlipped", receiver: .instance(kindOf: "NSView")))
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(inferredSendSlot.target == .selector(name: "isFlipped", receiverClassName: "NSView"))
        #expect(inferredSendSlot.summary == "globalOffsetTable slot -> send isFlipped to NSView instance")
    }

    @Test("A data object and a protocol are put in words, with no target on the wire", arguments: [
        (CodeReferenceTarget.dataObject(start: CodeLocation(imageIndex: 0, address: 0x6000), offset: 0), "data at 0x6000"),
        (.dataObject(start: CodeLocation(imageIndex: 0, address: 0x6000), offset: 0x18), "data at 0x6000+0x18"),
        (.dataObject(start: CodeLocation(imageIndex: 0, address: 0x6000), offset: nil), "data at 0x6000+?"),
        (.objectiveCProtocol(name: "NSCopying"), "protocol NSCopying"),
        (.swiftProtocol(descriptor: CodeLocation(imageIndex: 0, address: 0x7000)), "protocol at 0x7000"),
    ])
    func symbolicationNamesDataObjectsAndProtocols(target: CodeReferenceTarget, targetText: String) {
        var builder = FunctionReferenceBuilder(analyzer: Self.analyzer)
        let slot = CrossReferenceQuery.symbolication(
            AddressSymbolication(
                address: 0x5000,
                imagePath: Self.foundationPath,
                segmentName: "__DATA_CONST",
                sectionName: "__got",
                meaning: .pointerSlot(.globalOffsetTable, target: target)
            ),
            analyzer: Self.analyzer,
            builder: &builder
        )
        #expect(slot.kind == .pointerSlot)
        #expect(slot.target == nil)
        #expect(slot.summary == "globalOffsetTable slot -> " + targetText)
    }
}
#endif
