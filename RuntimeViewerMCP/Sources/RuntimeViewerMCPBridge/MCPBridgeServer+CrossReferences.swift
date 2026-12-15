import Foundation
import RuntimeViewerCore
import RuntimeViewerCrossReferences
import SwiftMCP

// MARK: - Cross Reference Tools

/// The Callers, Callees, TypeReferences, Symbolicate, Functions and
/// Disassemble tools. They live in an extension of their own so that only a
/// build with the cross-reference analysis offers them:
/// ``registerCrossReferenceToolsIfAvailable()`` installs them when
/// `RuntimeCrossReferences.isAvailable`, and a build from the public sources
/// lists none of them (proposal `cross-references-official-builds-only`).
///
/// `@MCPServer`'s `toolNaming` does not reach an extension's tools, so each
/// names itself as the server's PascalCase naming did.
@MCPExtension("CrossReferences")
extension MCPBridgeServer {
    /// How many functions the Functions tool lists when not given a limit:
    /// a framework has tens of thousands, and each one is a row of JSON in
    /// the model's context. Only the tool has it; the command line and
    /// `swift-section` list them all.
    static let defaultFunctionListLimit = 200

    /// Lists the code that calls a function or method, or sends a selector, across the images the window's engine has indexed — read from their arm64 machine code. Only indexed images are scanned: call loadImage first for the others.
    /// Answers within 30 seconds: a longer scan returns what it found with isComplete false, and calling again continues with the images not yet scanned.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter target: -[Class selector] or +[Class selector]; a Swift member as memberAddresses names it (SwiftUI.ViewGraph.updateOutputs(at:)); a symbol (_objc_msgSend, CFRelease, a mangled Swift name); an unslid address 0x… together with imagePath or imageName; or, with isSelector, a selector
    /// - Parameter isSelector: Treat target as a selector and list every send of it
    /// - Parameter imagePath: Full path of the image the target is in. An address needs it; it picks one of several definitions of a symbol; with scope "image", it is the image scanned. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    /// - Parameter scope: "indexed" (default) scans every indexed image; "image" scans the image named
    /// - Parameter receiverClassName: Keep only sends whose receiver is this class or is unknown
    /// - Parameter limit: Report at most this many references
    @MCPTool(name: "Callers", hints: [.readOnly])
    func callers(windowIdentifier: String, target: String, isSelector: Bool = false, imagePath: String? = nil, imageName: String? = nil, scope: String? = nil, receiverClassName: String? = nil, limit: Int? = nil) async throws -> MCPCrossReferencesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let subject = try await crossReferenceSubject(target, isSelector: isSelector, imagePath: targetImagePath, selectedImagePath: context.selectedImageNode?.path, engine: engine)
        let resolvedScope = try crossReferenceScope(scope, imagePath: targetImagePath)
        let options = RuntimeCrossReferenceQueryOptions(receiverClassName: receiverClassName, resultLimit: limit)
        let outcome = try await Self.references(within: crossReferenceTimeLimit) { reportProgress in
            try await engine.callers(of: subject, in: resolvedScope, options: options, reportProgress: reportProgress)
        }
        return Self.response(subject: Self.description(of: subject), outcome: outcome, timeLimit: crossReferenceTimeLimit)
    }

    /// Lists what a function or method references — calls, sends, types — in instruction order, read from its arm64 machine code.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter target: Spelled as for callers; a selector has no callees
    /// - Parameter imagePath: Full path of the image the target is in. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    /// - Parameter includeRuntimeHelperCalls: Keep retains, releases and other runtime helper calls
    /// - Parameter limit: Report at most this many references
    @MCPTool(name: "Callees", hints: [.readOnly])
    func callees(windowIdentifier: String, target: String, imagePath: String? = nil, imageName: String? = nil, includeRuntimeHelperCalls: Bool = false, limit: Int? = nil) async throws -> MCPCrossReferencesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let subject = try await crossReferenceSubject(target, isSelector: false, imagePath: targetImagePath, selectedImagePath: context.selectedImageNode?.path, engine: engine)
        let options = RuntimeCrossReferenceQueryOptions(includesRuntimeHelperCalls: includeRuntimeHelperCalls, resultLimit: limit)
        let outcome = try await Self.references(within: crossReferenceTimeLimit) { _ in
            try await engine.callees(of: subject, options: options)
        }
        return Self.response(subject: Self.description(of: subject), outcome: outcome, timeLimit: crossReferenceTimeLimit)
    }

    /// Lists the code that references a type — an Objective-C class, or a Swift struct, enum or class — across the indexed images: an instruction that takes the class or the type's metadata, or instantiates a mangled name that names it.
    /// Answers within 30 seconds, like callers.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter typeName: The name of the type
    /// - Parameter imagePath: Full path of the image that defines the type. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    /// - Parameter scope: "indexed" (default) scans every indexed image; "image" scans the image named
    /// - Parameter limit: Report at most this many references
    @MCPTool(name: "TypeReferences", hints: [.readOnly])
    func typeReferences(windowIdentifier: String, typeName: String, imagePath: String? = nil, imageName: String? = nil, scope: String? = nil, limit: Int? = nil) async throws -> MCPCrossReferencesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        guard let object = try await crossReferenceType(named: typeName, imagePath: targetImagePath, selectedImagePath: context.selectedImageNode?.path, engine: engine) else {
            throw MCPBridgeError.typeNotFound(name: typeName, scope: imagePath ?? imageName ?? "all loaded images")
        }
        let resolvedScope = try crossReferenceScope(scope, imagePath: targetImagePath)
        let options = RuntimeCrossReferenceQueryOptions(resultLimit: limit)
        let outcome = try await Self.references(within: crossReferenceTimeLimit) { reportProgress in
            try await engine.typeReferences(to: object, in: resolvedScope, options: options, reportProgress: reportProgress)
        }
        return Self.response(subject: object.displayName, outcome: outcome, timeLimit: crossReferenceTimeLimit)
    }

    /// Says what each unslid address is in the window's engine: inside which function and how far into it, a stub and where it leads, a pointer slot and what it holds, a string, or the nearest symbol.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter addresses: Unslid addresses as hexadecimal strings (0x…)
    /// - Parameter imagePath: Full path of the image the addresses are in; without it each is read in the first image that maps it. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    @MCPTool(name: "Symbolicate", hints: [.readOnly])
    func symbolicate(windowIdentifier: String, addresses: [String], imagePath: String? = nil, imageName: String? = nil) async throws -> MCPSymbolicateResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let parsedAddresses = try addresses.map(Self.parseAddress)
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let symbolications = try await engine.symbolicate(parsedAddresses, inImageAt: targetImagePath)
        return MCPSymbolicateResponse(symbolications: symbolications.map { MCPAddressSymbolicationInfo(RuntimeAddressSymbolicationRow($0)) })
    }

    // MARK: - Function Tools

    /// Lists an image's functions in address order, read from its arm64 machine code: where each starts, its size, what names it and where the name came from — symbol (the symbol table or the export trie), objc (an Objective-C method list) or swift (Swift metadata). A function nothing names has a context instead of a name: the functions that call it and the functions that take its address, found in its own image, which takes a scan of the whole image's code.
    /// Names are spelled as swift-section prints them: a Swift name demangled with its module, a C symbol with its leading underscore. A framework has tens of thousands of functions: without limit the first 200 are listed, with isComplete false and a note giving how many matched when there are more — narrow the list with nameContains or unnamedOnly, or raise limit. Pass an address or a displayName to disassemble.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full path of the image to list. Give it or imageName.
    /// - Parameter imageName: Short name of that image (Foundation, libobjc.A). Give it or imagePath.
    /// - Parameter unnamedOnly: List only the functions nothing names, each with who calls it and where its address is taken
    /// - Parameter nameContains: Keep only the named functions whose displayName contains this text, case-sensitively; a function nothing names never matches
    /// - Parameter limit: List at most this many, the first in address order; a positive number, 200 when not given
    @MCPTool(name: "Functions", hints: [.readOnly])
    func functions(windowIdentifier: String, imagePath: String? = nil, imageName: String? = nil, unnamedOnly: Bool = false, nameContains: String? = nil, limit: Int? = nil) async throws -> MCPFunctionsResponse {
        let engine = try await documentProvider.documentContext(forIdentifier: windowIdentifier).runtimeEngine
        if let limit, limit < 1 {
            throw MCPBridgeError.operationFailed("limit takes a positive number, not \(limit).")
        }
        let functionImagePath = try await functionImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let options = RuntimeFunctionListOptions(listsOnlyUnnamedFunctions: unnamedOnly, displayNameSubstring: nameContains, resultLimit: limit ?? Self.defaultFunctionListLimit)
        let list = try await engine.functions(inImageAt: functionImagePath, options: options)
        let note: String? = list.isComplete ? nil : "Listed the first \(list.functions.count) of \(list.matchedCount) functions; raise limit, or narrow with nameContains or unnamedOnly, for the rest."
        return MCPFunctionsResponse(
            functions: list.functions.map(MCPFunctionInfo.init),
            matchedCount: list.matchedCount,
            isComplete: list.isComplete,
            note: note,
            error: nil
        )
    }

    /// Disassembles one function of an image, read from its arm64 machine code, into the annotated text swift-section disassemble prints.
    /// The first line is the heading: the function's name, its image, start address, size and where the name came from. A function nothing names is headed by its address, image and size and by who calls it or where its address is taken — (no name; only called from -[NSCache initWithName:]), (no name; address taken in -[NSOperation start]). Then one line per instruction: address, mnemonic, operands.
    /// The operands stay as Capstone prints them, every address included; names go into a comment after ';' at the end of the line. A call's or a branch's target is named first: a function's name, or name+0x10 inside it, or the function a stub leads to. A branch inside this function, or into a function nothing names, adds no comment: its address, which can be passed back as address, is in the operands. Every other address an instruction makes — a class, a selector, a string, a pointer slot, a variable — is explained in the comment too, as is an Objective-C message send's method. Data inside the code prints as .long.
    /// Pass compact true for a text about 30% shorter that keeps every name but a repeated selector stub's: each line starts with the instruction's offset into the function (+0x1c) instead of its address, no column is padded, a branch inside the function goes to its offset, and a message send's comment names the method without repeating the stub's name. An offset is not an address: to pass one back as address, add it to the heading's start.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full path of the image the function is in. Give it or imageName.
    /// - Parameter imageName: Short name of that image (Foundation, libobjc.A). Give it or imagePath.
    /// - Parameter address: An unslid address anywhere in the function, hexadecimal (0x…). Give it or name, not both.
    /// - Parameter name: The function's whole name, equal to it as the image spells it (-[NSOperation start], _CFRelease, a mangled Swift name) or as it prints demangled (Foundation.Data.init(_:)) — containing it is not enough. When several functions share the name, the error lists their addresses: pick one with address. Give it or address, not both.
    /// - Parameter compact: Print the compact text, the one swift-section disassemble --compact prints: each line starts with the instruction's offset into the function (+0x1c), one space between the fields, a branch inside the function goes to its offset and a target outside it keeps its address, and a message send's comment names the method alone. Every other name the aligned text prints stays. False when not given.
    @MCPTool(name: "Disassemble", hints: [.readOnly])
    func disassemble(windowIdentifier: String, imagePath: String? = nil, imageName: String? = nil, address: String? = nil, name: String? = nil, compact: Bool? = nil) async throws -> MCPDisassembleResponse {
        let engine = try await documentProvider.documentContext(forIdentifier: windowIdentifier).runtimeEngine
        let selector: RuntimeFunctionSelector
        switch (address, name) {
        case (let address?, nil):
            selector = .address(try Self.parseAddress(address))
        case (nil, let name?):
            selector = .name(name)
        case (nil, nil):
            throw MCPBridgeError.operationFailed("Pick the function with address or name.")
        case (_?, _?):
            throw MCPBridgeError.operationFailed("Pick the function with address or name, not both.")
        }
        let functionImagePath = try await functionImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let style: RuntimeDisassemblyTextStyle = compact == true ? .compact : .aligned
        return MCPDisassembleResponse(try await engine.disassembly(of: selector, inImageAt: functionImagePath, style: style))
    }

    /// The one image a function tool names, loaded.
    private func functionImagePath(imagePath: String?, imageName: String?, engine: RuntimeEngine) async throws -> String {
        guard let path = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine) else {
            throw MCPBridgeError.operationFailed("Name the image with imagePath or imageName.")
        }
        return path
    }

    /// An unslid address a tool takes, as a hexadecimal string with or
    /// without `0x`.
    private static func parseAddress(_ text: String) throws -> UInt64 {
        let digits = text.lowercased().hasPrefix("0x") ? text.dropFirst(2) : Substring(text)
        guard let address = UInt64(digits, radix: 16) else {
            throw MCPBridgeError.operationFailed("'\(text)' is not a hexadecimal address.")
        }
        return address
    }

    /// What a cross-reference query found within `timeLimit`.
    struct CrossReferenceOutcome: Sendable {
        let references: [RuntimeCrossReference]
        let isComplete: Bool
        let didRunOutOfTime: Bool
    }

    /// Runs `query`, keeping what its progress reports carry, and answers
    /// with those once `timeLimit` passes: the query is then cancelled, which
    /// stops the scan where it runs, and the images it finished stay cached
    /// for the next call.
    static func references(
        within timeLimit: Duration,
        _ query: @escaping @Sendable (_ reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void) async throws -> RuntimeCrossReferenceQueryResult
    ) async throws -> CrossReferenceOutcome {
        let collected = CollectedReferences()
        return try await withThrowingTaskGroup(of: CrossReferenceOutcome?.self) { group in
            group.addTask {
                let result = try await query { progress in await collected.append(progress.references) }
                return CrossReferenceOutcome(references: result.references, isComplete: result.isComplete, didRunOutOfTime: false)
            }
            group.addTask {
                try await Task.sleep(for: timeLimit)
                return nil
            }
            defer { group.cancelAll() }
            if let finished = try await group.next() ?? nil {
                return finished
            }
            return CrossReferenceOutcome(references: await collected.references, isComplete: false, didRunOutOfTime: true)
        }
    }

    private actor CollectedReferences {
        private(set) var references: [RuntimeCrossReference] = []

        func append(_ more: [RuntimeCrossReference]) {
            references += more
        }
    }

    private static func response(subject: String, outcome: CrossReferenceOutcome, timeLimit: Duration) -> MCPCrossReferencesResponse {
        let note: String? = if outcome.didRunOutOfTime {
            "Stopped after \(timeLimit.components.seconds) seconds with the references of the images scanned so far. Those images are cached: call again with the same arguments to continue with the rest."
        } else if !outcome.isComplete {
            "The limit was reached; raise it, or narrow the scope, for the rest."
        } else {
            nil
        }
        return MCPCrossReferencesResponse(
            subject: subject,
            references: outcome.references.map { MCPCrossReferenceInfo(RuntimeCrossReferenceRow($0)) },
            isComplete: outcome.isComplete,
            note: note,
            error: nil
        )
    }

    /// The one image a cross-reference tool names, loaded; `nil` when it
    /// names none.
    private func crossReferenceImagePath(imagePath: String?, imageName: String?, engine: RuntimeEngine) async throws -> String? {
        guard imagePath != nil || imageName != nil else { return nil }
        return try await resolveImagePaths(requestImagePath: imagePath, requestImageName: imageName, selectedImagePath: nil, engine: engine).sorted().first
    }

    private func crossReferenceType(named typeName: String, imagePath: String?, selectedImagePath: String?, engine: RuntimeEngine) async throws -> RuntimeObject? {
        for path in try await resolveImagePaths(requestImagePath: imagePath, requestImageName: nil, selectedImagePath: selectedImagePath, engine: engine).sorted() {
            if let object = findObject(named: typeName, in: try await engine.objects(in: path)) { return object }
        }
        return nil
    }

    private func crossReferenceSubject(_ target: String, isSelector: Bool, imagePath: String?, selectedImagePath: String?, engine: RuntimeEngine) async throws -> RuntimeCrossReferenceSubject {
        try await RuntimeCrossReferenceTargetResolution.subject(forTarget: target, isSelector: isSelector, imagePath: imagePath, engine: engine) { typeName in
            try await self.crossReferenceType(named: typeName, imagePath: imagePath, selectedImagePath: selectedImagePath, engine: engine)
        }
    }

    private func crossReferenceScope(_ scope: String?, imagePath: String?) throws -> RuntimeCrossReferenceScope {
        switch scope {
        case nil, "indexed":
            return .indexedImages
        case "image":
            guard let imagePath else { throw MCPBridgeError.operationFailed("scope \"image\" scans the image imagePath or imageName names; name one.") }
            return .image(path: imagePath)
        case let other?:
            throw MCPBridgeError.operationFailed("scope is \"indexed\" or \"image\", not \"\(other)\".")
        }
    }

    private static func description(of subject: RuntimeCrossReferenceSubject) -> String {
        switch subject {
        case .function(let imagePath, let address):
            "0x\(String(address, radix: 16)) in \((imagePath as NSString).lastPathComponent)"
        case .member(let member):
            member.kind.isObjC ? "\(member.isStatic ? "+" : "-")[\(member.object.displayName) \(member.name)]" : "\(member.object.displayName).\(member.name)"
        case .selector(let selector):
            selector
        }
    }
}

extension MCPBridgeServer {
    /// Installs the cross-reference tools when this build has the analysis.
    /// The server is complete without them; every server that serves clients
    /// calls this once, before its transport starts.
    func registerCrossReferenceToolsIfAvailable() async {
        guard RuntimeCrossReferences.isAvailable else { return }
        await CrossReferences.register(in: self)
    }
}
