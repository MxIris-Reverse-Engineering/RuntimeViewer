import Testing
import Foundation
import RuntimeViewerCore
@testable import RuntimeViewerCrossReferences

/// The commands cross a process boundary between two builds — the app and an
/// XPC service, a host and an injected payload — so the names and the encoded
/// form are a contract, not an implementation detail.
@Suite("Cross-reference command wire format")
struct CrossReferenceWireFormatTests {
    /// Every command this module installs, with the short name it goes by on
    /// the wire. `RuntimeCrossReferencesInstallationTests` checks this list
    /// against what `install()` puts on a connection, so a new command fails
    /// there until its name is written down here.
    static let documentedCommandNames: [(commandName: RuntimeEngine.CommandName, shortName: String)] = [
        (.crossReferenceCallees, "crossReferenceCallees"),
        (.crossReferenceCallers, "crossReferenceCallers"),
        (.crossReferenceTypeReferences, "crossReferenceTypeReferences"),
        (.crossReferencePrepare, "crossReferencePrepare"),
        (.crossReferenceSetPreparedByteLimit, "crossReferenceSetPreparedByteLimit"),
        (.crossReferencePreparedByteCount, "crossReferencePreparedByteCount"),
        (.crossReferenceSymbolicate, "crossReferenceSymbolicate"),
        (.crossReferenceLocateSymbol, "crossReferenceLocateSymbol"),
        (.crossReferenceFunctions, "crossReferenceFunctions"),
        (.crossReferenceDisassemble, "crossReferenceDisassemble"),
    ]

    @Test("Command names are the documented strings")
    func commandNames() {
        let prefix = "com.RuntimeViewer.RuntimeViewerCore.RuntimeEngine."
        for (commandName, shortName) in Self.documentedCommandNames {
            #expect(commandName.commandName == prefix + shortName)
        }
    }

    @Test("Request types name their own command")
    func requestTypesNameTheirCommand() {
        #expect(RuntimeCrossReferences.CalleesCommand.commandName == RuntimeEngine.CommandName.crossReferenceCallees.commandName)
        #expect(RuntimeCrossReferences.CallersCommand.commandName == RuntimeEngine.CommandName.crossReferenceCallers.commandName)
        // Cancelling a caller must stop a scan of thousands of images where it
        // runs, not only where it was asked.
        #expect(RuntimeCrossReferences.CallersCommand.cancelsAcrossConnections)
        #expect(RuntimeCrossReferences.TypeReferencesCommand.commandName == RuntimeEngine.CommandName.crossReferenceTypeReferences.commandName)
        #expect(RuntimeCrossReferences.TypeReferencesCommand.cancelsAcrossConnections)
        #expect(RuntimeCrossReferences.FunctionsCommand.commandName == RuntimeEngine.CommandName.crossReferenceFunctions.commandName)
        #expect(RuntimeCrossReferences.DisassembleCommand.commandName == RuntimeEngine.CommandName.crossReferenceDisassemble.commandName)
    }

    @Test("A function list request and a disassembly request survive a round trip")
    func functionRequestsRoundTrip() throws {
        let functions = RuntimeCrossReferences.FunctionsCommand(
            imagePath: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
            options: RuntimeFunctionListOptions(listsOnlyUnnamedFunctions: true, displayNameSubstring: "NSOperation", resultLimit: 20)
        )
        let decodedFunctions = try roundTrip(functions)
        #expect(decodedFunctions.imagePath == functions.imagePath)
        #expect(decodedFunctions.options == functions.options)

        for selector: RuntimeFunctionSelector in [.address(0x1_80BF_F334), .name("-[NSOperation start]")] {
            let disassemble = RuntimeCrossReferences.DisassembleCommand(function: selector, imagePath: functions.imagePath)
            let decodedDisassemble = try roundTrip(disassemble)
            #expect(decodedDisassemble.function == selector)
            #expect(decodedDisassemble.imagePath == disassemble.imagePath)
        }
    }

    @Test("A disassembly request's text style survives a round trip", arguments: [
        (RuntimeDisassemblyTextStyle.aligned, "aligned"),
        (.compact, "compact"),
    ])
    func theStyleRoundTrips(style: RuntimeDisassemblyTextStyle, wireName: String) throws {
        let command = RuntimeCrossReferences.DisassembleCommand(
            function: .name("-[NSOperation start]"),
            imagePath: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
            style: style
        )
        let decoded = try roundTrip(command)
        #expect(decoded.style == style)
        #expect(decoded.function == command.function)
        #expect(decoded.imagePath == command.imagePath)
        // The raw values are the wire form.
        #expect(try JSONEncoder().encode(style) == Data("\"\(wireName)\"".utf8))
    }

    @Test("A disassembly request from a peer that predates the text style decodes as aligned")
    func aDisassembleCommandWithoutAStyleDecodesAsAligned() throws {
        let command = RuntimeCrossReferences.DisassembleCommand(
            function: .address(0x1_80BF_F334),
            imagePath: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation",
            style: .compact
        )
        // What an earlier build sends: the same request without the field.
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(command)) as? [String: Any])
        try #require(fields.removeValue(forKey: "style") != nil)
        let earlierRequest = try JSONSerialization.data(withJSONObject: fields)

        let decoded = try JSONDecoder().decode(RuntimeCrossReferences.DisassembleCommand.self, from: earlierRequest)

        #expect(decoded.style == .aligned)
        #expect(decoded.function == command.function)
        #expect(decoded.imagePath == command.imagePath)
    }

    @Test("A function list and a disassembly survive a round trip, a context and every optional field included")
    func functionResultsRoundTrip() throws {
        let imagePath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
        let named = RuntimeFunctionRow(imagePath: imagePath, address: "0x180bff334", size: 1344, name: "-[NSOperation start]", nameSource: "symbol", displayName: "-[NSOperation start]", context: nil)
        let unnamed = RuntimeFunctionRow(
            imagePath: imagePath,
            address: "0x180bcf260",
            size: 76,
            name: nil,
            nameSource: nil,
            displayName: nil,
            context: RuntimeFunctionRow.Context(
                summary: "only called from -[NSOperation start]",
                callers: [RuntimeFunctionRow.Mention(address: "0x180bff334", name: "-[NSOperation start]")],
                addressTakers: [RuntimeFunctionRow.Mention(address: "0x180bc0000", name: nil)]
            )
        )
        #expect(named.imageName == "Foundation")
        let list = RuntimeFunctionList(functions: [named, unnamed], matchedCount: 2279, isComplete: false)
        #expect(try roundTrip(list) == list)
        let disassembly = RuntimeFunctionDisassembly(function: unnamed, text: "0x180bcf260  Foundation  76 bytes  (no name; only called from -[NSOperation start])\n0x180bcf260  ret\n")
        #expect(try roundTrip(disassembly) == disassembly)
    }

    @Test("A type references request survives a round trip")
    func typeReferencesRequestRoundTrip() throws {
        let command = RuntimeCrossReferences.TypeReferencesCommand(
            object: RuntimeObject(name: "10Foundation3URLV", displayName: "URL", kind: .swift(.type(.struct)), imagePath: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation", children: []),
            scope: .image(path: "/System/Library/Frameworks/SharedWithYou.framework/Versions/A/SharedWithYou"),
            options: RuntimeCrossReferenceQueryOptions(resultLimit: 50)
        )
        let decoded = try JSONDecoder().decode(RuntimeCrossReferences.TypeReferencesCommand.self, from: JSONEncoder().encode(command))
        #expect(decoded.object == command.object)
        #expect(decoded.scope == command.scope)
        #expect(decoded.options == command.options)
    }

    @Test("A callers request survives a round trip")
    func callersRequestRoundTrip() throws {
        let command = RuntimeCrossReferences.CallersCommand(
            subject: .function(imagePath: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit", address: 0x1_8AE3_35C0),
            scope: .indexedImages,
            options: RuntimeCrossReferenceQueryOptions(includesRuntimeHelperCalls: true, receiverClassName: "NSWindow", resultLimit: 200, maximumConcurrentScans: 6)
        )
        let decoded = try JSONDecoder().decode(RuntimeCrossReferences.CallersCommand.self, from: JSONEncoder().encode(command))
        #expect(decoded.subject == command.subject)
        #expect(decoded.scope == command.scope)
        #expect(decoded.options == command.options)
    }

    @Test("Every subject survives a round trip", arguments: [
        RuntimeCrossReferenceSubject.function(imagePath: "/usr/lib/libobjc.A.dylib", address: 0x1_8000_1000),
        .selector("makeKeyAndOrderFront:"),
        .member(RuntimeMemberReference(
            object: RuntimeObject(name: "NSObject", displayName: "NSObject", kind: .objc(.type(.class)), imagePath: "/usr/lib/libobjc.A.dylib", children: []),
            name: "description",
            kind: .objcMethod,
            isStatic: false
        )),
    ])
    func subjectRoundTrip(_ subject: RuntimeCrossReferenceSubject) throws {
        #expect(try roundTrip(subject) == subject)
    }

    @Test("A result with every kind of target survives a round trip")
    func resultRoundTrip() throws {
        let caller = RuntimeFunctionReference(
            imagePath: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit",
            address: 0x1_8AE3_35C0,
            displayName: "-[NSWindow makeKeyAndOrderFront:]",
            symbolName: "-[NSWindow makeKeyAndOrderFront:]",
            member: nil,
            foldedSymbolCount: 0
        )
        let unnamed = RuntimeFunctionReference(imagePath: caller.imagePath, address: 0x1_8AE3_0000, displayName: nil, symbolName: nil, member: nil, foldedSymbolCount: 0)
        let targets: [RuntimeCrossReferenceTarget] = [
            .function(unnamed),
            .importedSymbol(name: "_CFRelease"),
            .selector(name: "orderWindow:relativeTo:", receiverClassName: "NSWindow"),
            .selector(name: "count", receiverClassName: nil),
            .type(name: "NSWindow", object: nil),
            .type(name: "URL", object: RuntimeObject(name: "10Foundation3URLV", displayName: "URL", kind: .swift(.type(.struct)), imagePath: "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation", children: [])),
            .indirect(tableOffset: 0x30, pointerAuthenticationConstant: 0x60F0),
            .unrecognizedCode(address: 0x1234),
        ]
        let result = RuntimeCrossReferenceQueryResult(
            references: targets.enumerated().map { index, target in
                RuntimeCrossReference(
                    referencingFunction: caller,
                    instructionAddress: caller.address + UInt64(index * 4),
                    kind: .call,
                    target: target,
                    precision: .exact,
                    isRuntimeHelperCall: false
                )
            },
            isComplete: false
        )
        #expect(try roundTrip(result) == result)
    }

    @Test("Every error says what went wrong, with what it was about")
    func errorsDescribeThemselves() {
        // A handler's thrown error reaches the host as its description only, so
        // every case must say what went wrong on its own, and name its subject.
        let errors: [(error: RuntimeCrossReferenceError, mentions: [String])] = [
            (.unsupportedArchitecture, ["arm64"]),
            (.imageNotFound(path: "/nowhere"), ["/nowhere"]),
            (.functionNotFound(imagePath: "/usr/lib/libobjc.A.dylib", address: 0x10), ["/usr/lib/libobjc.A.dylib", "0x10"]),
            (.memberNotFound(objectName: "NSObject", memberName: "nothing"), ["NSObject", "nothing"]),
            (.selectorHasNoCallees("count"), ["count"]),
            (.typeNotFound(objectName: "NSCopying"), ["NSCopying"]),
            (.addressNeedsImage(address: 0x1880a1000), ["0x1880a1000", "image"]),
            (.targetNotFound("_nowhere"), ["_nowhere"]),
            (.ambiguousTarget("_twice", imagePaths: ["/usr/lib/libA.dylib", "/usr/lib/libB.dylib"]), ["_twice", "libA", "libB"]),
            (.functionNameNotFound(name: "-[NSNothing nothing]", imagePath: "/usr/lib/libA.dylib"), ["-[NSNothing nothing]", "libA"]),
            (.ambiguousFunctionName(name: "Foundation.Data.init(_:)", imagePath: "/usr/lib/libA.dylib", addresses: [0x3f00, 0x3f80]), ["Foundation.Data.init(_:)", "libA", "0x3f00", "0x3f80", "address"]),
            (.unavailableInThisBuild, ["build", "official releases"]),
        ]
        for (error, mentions) in errors {
            let description = error.errorDescription ?? ""
            #expect(mentions.allSatisfy(description.contains), "\(description)")
        }
    }

    @Test("A symbolication and a symbol's location survive the wire")
    func symbolicationRoundTrips() throws {
        let function = RuntimeFunctionReference(imagePath: "/usr/lib/libobjc.A.dylib", address: 0x1_8000_0000, displayName: "objc_storeStrong", symbolName: "_objc_storeStrong", member: nil, foldedSymbolCount: 1)
        let symbolications = [
            RuntimeAddressSymbolication(address: 0x1_8000_0010, imagePath: function.imagePath, segmentName: "__TEXT", sectionName: "__text", kind: .function, function: function, offset: 0x10, summary: "objc_storeStrong+0x10"),
            RuntimeAddressSymbolication(address: 0x1_9000_0000, imagePath: function.imagePath, segmentName: "__TEXT", sectionName: "__auth_stubs", kind: .stub, hops: [0x1_9000_0000], target: .importedSymbol(name: "_objc_release"), summary: "stub -> _objc_release (imported)"),
            RuntimeAddressSymbolication(address: 0x10, imagePath: nil, segmentName: nil, sectionName: nil, kind: .unmapped, summary: "unmapped"),
        ]
        #expect(try roundTrip(symbolications) == symbolications)
        let location = RuntimeSymbolLocation(imagePath: function.imagePath, address: function.address)
        #expect(try roundTrip(location) == location)
    }

    private func roundTrip<Value: Codable>(_ value: Value) throws -> Value {
        try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(value))
    }
}
