// The analysis is compiled with the SwiftDisassembler trait only.
#if SwiftDisassembler && arch(arm64)
import Testing
import Foundation
import RuntimeViewerCore
import CrossReferenceAnalysis
import AnnotatedDisassembly
@testable import RuntimeViewerCrossReferences

/// The function list and the annotated disassembly, against the images this
/// process maps — the same code the engine's process reads in the app. The
/// text is swift-disassembler's own: what the commands add is picking the
/// function, the context of one nothing names, and the trip to the engine's
/// process, so every expectation is the library's answer for the same
/// function, never text written down here.
///
/// Whatever spells every name of an image or scans its whole code reads
/// `libswift_Concurrency`, about three thousand functions: Foundation's
/// tens of thousands keep a core busy for minutes in a debug build, and
/// the preparation suites' deadlines run out beside it.
@Suite("Function list and annotated disassembly")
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

    private static func function(named symbol: String, inImageAt path: String) throws -> CodeFunction {
        try #require(analyzer.functions(inImageAt: imageIndex(ofImageAt: path)).first { $0.name == .symbol(symbol) })
    }

    /// The image's named functions by the name they print, each list in
    /// address order.
    private static func namedFunctionsByDisplayName(inImageAt path: String) throws -> [String: [CodeFunction]] {
        var functionsByDisplayName: [String: [CodeFunction]] = [:]
        for function in analyzer.functions(inImageAt: try imageIndex(ofImageAt: path)) {
            guard let name = function.name else { continue }
            functionsByDisplayName[name.displayName(), default: []].append(function)
        }
        return functionsByDisplayName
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

    // MARK: - Disassembly

    @Test("A function picked by name disassembles to swift-disassembler's annotated text, word for word")
    func disassemblyByNameIsTheLibrarysText() async throws {
        let function = try Self.function(named: "-[NSOperation start]", inImageAt: Self.foundationPath)
        let expectedText = try Self.analyzer.disassembly(of: function).annotatedText()

        let disassembly = try await Self.makeEngine("disassemble-by-name").disassembly(of: .name("-[NSOperation start]"), inImageAt: Self.foundationPath)

        #expect(disassembly.text == expectedText)
        #expect(disassembly.function.address == "0x" + String(function.location.address, radix: 16))
        #expect(disassembly.function.size == function.size)
        #expect(disassembly.function.name == "-[NSOperation start]")
        #expect(disassembly.function.nameSource == "symbol")
        #expect(disassembly.function.displayName == "-[NSOperation start]")
        #expect(disassembly.function.context == nil)
    }

    @Test("The compact style disassembles to swift-disassembler's compact text, word for word")
    func compactDisassemblyIsTheLibrarysCompactText() async throws {
        let function = try Self.function(named: "-[NSOperation start]", inImageAt: Self.foundationPath)
        let functionDisassembly = try Self.analyzer.disassembly(of: function)
        let expectedText = functionDisassembly.annotatedText(style: .compact)
        // The two styles must differ for the comparison to say which one the
        // engine printed.
        try #require(expectedText != functionDisassembly.annotatedText())

        let disassembly = try await Self.makeEngine("disassemble-compact").disassembly(of: .name("-[NSOperation start]"), inImageAt: Self.foundationPath, style: .compact)

        #expect(disassembly.text == expectedText)
        #expect(disassembly.function.address == "0x" + String(function.location.address, radix: 16))
        #expect(disassembly.function.name == "-[NSOperation start]")
    }

    @Test("An address anywhere in a function picks that function")
    func disassemblyByAddressPicksTheFunctionHoldingIt() async throws {
        let function = try Self.function(named: "-[NSOperation start]", inImageAt: Self.foundationPath)

        let disassembly = try await Self.makeEngine("disassemble-by-address").disassembly(of: .address(function.location.address + 8), inImageAt: Self.foundationPath)

        #expect(disassembly.function.address == "0x" + String(function.location.address, radix: 16))
        #expect(disassembly.text == (try Self.analyzer.disassembly(of: function).annotatedText()))
    }

    @Test("A disassembly counts the images it named functions in, whose tables are let go past the limit")
    func disassemblyCountsTheImagesItNamedFunctionsIn() async throws {
        let session = CrossReferenceSession(maximumConcurrentScans: 1, preparesPrefilters: false, imagesOutsideSharedCache: { [] })
        let query = CrossReferenceQuery(engine: Self.makeEngine("disassembly-counts-tables"), session: session) { [Self.foundationPath] }
        _ = try await query.disassembly(of: .name("-[NSOperation start]"), inImageAt: Self.foundationPath)
        let (analyzer, generation) = try session.currentAnalyzer()
        let foundation = try #require(CrossReferenceQuery.imageIndex(forPath: Self.foundationPath, in: analyzer))
        // Naming the functions its calls land in — libobjc's at least —
        // built those images' tables.
        let otherImagesWithData = analyzer.images.indices.filter { $0 != foundation && analyzer.approximateByteCount(ofImageDataAt: $0) > 0 }
        try #require(!otherImagesWithData.isEmpty)

        // One image short of the limit besides Foundation: only the images
        // the disassembly named take the count past it.
        let unrelatedImages = analyzer.images.indices
            .filter { $0 != foundation && !otherImagesWithData.contains($0) }
            .prefix(CrossReferenceSession.functionTableImageLimit - 1)
        session.noteFunctionTables(ofImagesAt: unrelatedImages, generation: generation)

        for imageIndex in otherImagesWithData {
            #expect(analyzer.approximateByteCount(ofImageDataAt: imageIndex) == 0, "\(analyzer.imagePaths[imageIndex]) kept its table")
        }
    }

    @Test(
        "A selection that fails still counts the image whose table it built",
        arguments: [RuntimeFunctionSelector.name("-[NSNothing nothing]"), .address(1)]
    )
    func failedSelectionCountsItsImage(selector: RuntimeFunctionSelector) async throws {
        let engineName = switch selector {
        case .name: "failed-selection-by-name"
        case .address: "failed-selection-by-address"
        }
        let session = CrossReferenceSession(maximumConcurrentScans: 1, preparesPrefilters: false, imagesOutsideSharedCache: { [] })
        let query = CrossReferenceQuery(engine: Self.makeEngine(engineName), session: session) { [Self.libobjcPath] }
        await #expect(throws: RuntimeCrossReferenceError.self) {
            try await query.disassembly(of: selector, inImageAt: Self.libobjcPath)
        }
        let (analyzer, generation) = try session.currentAnalyzer()
        let libobjc = try #require(CrossReferenceQuery.imageIndex(forPath: Self.libobjcPath, in: analyzer))
        // Looking for the function built the image's table, found or not.
        try #require(analyzer.approximateByteCount(ofImageDataAt: libobjc) > 0)

        // Exactly the limit of other images: only libobjc's table, counted,
        // takes the count past it.
        let otherImages = analyzer.images.indices.filter { $0 != libobjc }.prefix(CrossReferenceSession.functionTableImageLimit)
        session.noteFunctionTables(ofImagesAt: otherImages, generation: generation)

        #expect(analyzer.approximateByteCount(ofImageDataAt: libobjc) == 0, "libobjc kept its table")
    }

    @Test("A Swift function picked by its demangled name")
    func disassemblyByDemangledName() async throws {
        // The first Swift symbol whose printed name no other function of the
        // image shares.
        let functionsByDisplayName = try Self.namedFunctionsByDisplayName(inImageAt: Self.concurrencyPath)
        let (displayName, functions) = try #require(functionsByDisplayName.filter { displayName, functions in
            guard functions.count == 1, case .symbol(let symbol)? = functions[0].name else { return false }
            return symbol.hasPrefix("_$s") && displayName != symbol
        }.min { $0.key < $1.key })

        let disassembly = try await Self.makeQuery().disassembly(of: .name(displayName), inImageAt: Self.concurrencyPath)

        #expect(disassembly.function.address == "0x" + String(functions[0].location.address, radix: 16))
        #expect(disassembly.function.displayName == displayName)
    }

    @Test("A function nothing names is headed with who calls it, as the library heads it")
    func unnamedFunctionIsHeadedWithItsContext() async throws {
        let imageIndex = try Self.imageIndex(ofImageAt: Self.concurrencyPath)
        let contexts = Self.analyzer.unnamedFunctionContexts(inImageAt: imageIndex)
        let function = try #require(Self.analyzer.functions(inImageAt: imageIndex).first { function in
            function.name == nil && contexts[function.location]?.callers.count == 1
        })
        let context = try #require(contexts[function.location])

        let disassembly = try await Self.makeEngine("disassemble-unnamed").disassembly(of: .address(function.location.address), inImageAt: Self.concurrencyPath)

        #expect(disassembly.text == (try Self.analyzer.disassembly(of: function, context: context).annotatedText(context: context)))
        #expect(disassembly.text.contains("(no name; \(context.summary()))"))
        #expect(disassembly.function.context?.summary == context.summary())
    }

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

    @Test("A start that is a jump table disassembles with its context as table entries")
    func jumpTableDisassemblyUsesItsContext() async throws {
        let imageIndex = try Self.imageIndex(ofImageAt: Self.attributeGraphPath)
        let contexts = Self.analyzer.unnamedFunctionContexts(inImageAt: imageIndex)
        let jumpTableFunction = try #require(Self.analyzer.functions(inImageAt: imageIndex).first { function in
            function.name == nil && contexts[function.location]?.jumpTable != nil
        })
        let context = try #require(contexts[jumpTableFunction.location])
        let expectedText = try Self.analyzer.disassembly(of: jumpTableFunction, context: context).annotatedText(context: context)
        let withoutContextText = try Self.analyzer.disassembly(of: jumpTableFunction).annotatedText(context: context)
        try #require(expectedText != withoutContextText)

        let disassembly = try await Self.makeEngine("disassemble-jump-table").disassembly(of: .address(jumpTableFunction.location.address), inImageAt: Self.attributeGraphPath)

        #expect(disassembly.text == expectedText)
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

    @Test("A name no function has, an address in no function, a name several functions share, and an image nothing maps are errors")
    func disassemblyErrors() async throws {
        let query = Self.makeQuery()
        await #expect(throws: RuntimeCrossReferenceError.functionNameNotFound(name: "-[NSNothing nothing]", imagePath: Self.foundationPath)) {
            try await query.disassembly(of: .name("-[NSNothing nothing]"), inImageAt: Self.foundationPath)
        }
        await #expect(throws: RuntimeCrossReferenceError.functionNotFound(imagePath: Self.libobjcPath, address: 1)) {
            try await query.disassembly(of: .address(1), inImageAt: Self.libobjcPath)
        }
        await #expect(throws: RuntimeCrossReferenceError.imageNotFound(path: "/nowhere/libNothing.dylib")) {
            try await query.disassembly(of: .address(0x1000), inImageAt: "/nowhere/libNothing.dylib")
        }
        await #expect(throws: RuntimeCrossReferenceError.imageNotFound(path: "/nowhere/libNothing.dylib")) {
            try await query.functions(inImageAt: "/nowhere/libNothing.dylib", options: RuntimeFunctionListOptions())
        }

        // Overloads print alike: `.simplified` leaves argument types out.
        let functionsByDisplayName = try Self.namedFunctionsByDisplayName(inImageAt: Self.concurrencyPath)
        let (sharedName, sharingFunctions) = try #require(functionsByDisplayName.filter { $0.value.count > 1 }.min { $0.key < $1.key })
        // A name matches a function's spelling too.
        let addresses = functionsByDisplayName.values.joined()
            .filter { $0.name?.spelling == sharedName && $0.name?.displayName() != sharedName }
            .map(\.location.address) + sharingFunctions.map(\.location.address)
        await #expect(throws: RuntimeCrossReferenceError.ambiguousFunctionName(name: sharedName, imagePath: Self.concurrencyPath, addresses: addresses.sorted())) {
            try await query.disassembly(of: .name(sharedName), inImageAt: Self.concurrencyPath)
        }
    }
}
#endif
