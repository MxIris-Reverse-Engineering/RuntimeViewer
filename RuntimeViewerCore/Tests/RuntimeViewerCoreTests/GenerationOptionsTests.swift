import Testing
import Foundation
@testable import RuntimeViewerCore

@Suite("ObjCGenerationOptions")
struct ObjCGenerationOptionsTests {
    @Test("default options have all strips disabled and all adds disabled")
    func defaultOptions() {
        let options = ObjCGenerationOptions.default
        #expect(options.stripProtocolConformance == false)
        #expect(options.stripOverrides == false)
        #expect(options.stripSynthesizedIvars == false)
        #expect(options.stripSynthesizedMethods == false)
        #expect(options.stripCtorMethod == false)
        #expect(options.stripDtorMethod == false)
        #expect(options.addIvarOffsetComments == false)
        #expect(options.addPropertyAttributesComments == false)
        #expect(options.addMethodIMPAddressComments == false)
        #expect(options.addPropertyAccessorAddressComments == false)
        #expect(options.printExportedDeclarationsOnly == false)
    }

    @Test("custom initialization sets all fields")
    func customInit() {
        let options = ObjCGenerationOptions(
            stripProtocolConformance: true,
            stripOverrides: true,
            stripSynthesizedIvars: true,
            stripSynthesizedMethods: true,
            stripCtorMethod: true,
            stripDtorMethod: true,
            addIvarOffsetComments: true,
            addPropertyAttributesComments: true,
            addMethodIMPAddressComments: true,
            addPropertyAccessorAddressComments: true
        )
        #expect(options.stripProtocolConformance == true)
        #expect(options.stripOverrides == true)
        #expect(options.addIvarOffsetComments == true)
        #expect(options.addMethodIMPAddressComments == true)
    }

    @Test("Equatable conformance")
    func equatable() {
        let a = ObjCGenerationOptions.default
        let b = ObjCGenerationOptions.default
        #expect(a == b)

        let c = ObjCGenerationOptions(stripProtocolConformance: true)
        #expect(a != c)
    }

    @Test("Codable round-trip")
    func codable() throws {
        let original = ObjCGenerationOptions(
            stripProtocolConformance: true,
            stripOverrides: false,
            addIvarOffsetComments: true
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ObjCGenerationOptions.self, from: data)
        #expect(decoded == original)
    }

    /// Generation Options are kept in the user's defaults; one saved by a
    /// release without the option has no key for it.
    @Test("options saved before Print Exported Declarations Only existed decode with it off")
    func optionsSavedBeforeExportedOnlyDecodeWithItOff() throws {
        let savedObjCOptions = Data(#"{"stripOverrides":true,"addIvarOffsetComments":true}"#.utf8)
        let decodedObjCOptions = try JSONDecoder().decode(ObjCGenerationOptions.self, from: savedObjCOptions)
        #expect(decodedObjCOptions.printExportedDeclarationsOnly == false)
        #expect(decodedObjCOptions.stripOverrides == true)
        #expect(decodedObjCOptions.addIvarOffsetComments == true)

        let savedOptions = Data(#"{"objcHeaderOptions":{"stripOverrides":true}}"#.utf8)
        let decodedOptions = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: savedOptions)
        #expect(decodedOptions.objcHeaderOptions.printExportedDeclarationsOnly == false)
        #expect(decodedOptions.objcHeaderOptions.stripOverrides == true)
    }

    /// The options the content pane prints with are the ones Find reads the
    /// corpus under (`RuntimeInterfaceVisibility`), by the option name the
    /// marked rendering conditions its regions on.
    @Test("Print Exported Declarations Only switches the marked rendering's option of the same name")
    func exportedOnlyReachesTheMarkedRendering() {
        var options = RuntimeObjectInterface.GenerationOptions()
        #expect(!RuntimeInterfaceVisibility(options).isOptionEnabled("objc.printExportedDeclarationsOnly"))

        options.objcHeaderOptions.printExportedDeclarationsOnly = true
        #expect(RuntimeInterfaceVisibility(options).isOptionEnabled("objc.printExportedDeclarationsOnly"))
        #expect(!RuntimeInterfaceVisibility(options).isOptionEnabled("swift.printExportedDeclarationsOnly"))
    }
}

@Suite("SwiftGenerationOptions")
struct SwiftGenerationOptionsTests {
    @Test("default options")
    func defaultOptions() {
        let options = SwiftGenerationOptions.default
        #expect(options.printStrippedSymbolicItem == true)
        #expect(options.printFieldOffset == false)
        #expect(options.printExpandedFieldOffset == false)
        #expect(options.printVTableOffset == false)
        #expect(options.printPWTOffset == false)
        #expect(options.printMemberAddress == false)
        #expect(options.printTypeLayout == false)
        #expect(options.printEnumLayout == false)
        #expect(options.synthesizeOpaqueType == false)
        #expect(options.memberSortOrder == .byCategory)
        #expect(options.printExportedDeclarationsOnly == false)
        #expect(options.expandsMacros == false)
    }

    /// The release that adds Expand Macros prints macro expansions folded by
    /// default, and so does every saved set of options without its key.
    @Test("options saved before Expand Macros existed decode with the expansions folded")
    func optionsSavedBeforeExpandMacrosDecodeFolded() throws {
        let savedSwiftOptions = Data(#"{"printFieldOffset":true,"printExportedDeclarationsOnly":true}"#.utf8)
        let decodedSwiftOptions = try JSONDecoder().decode(SwiftGenerationOptions.self, from: savedSwiftOptions)
        #expect(decodedSwiftOptions.expandsMacros == false)
        #expect(decodedSwiftOptions.printExportedDeclarationsOnly == true)

        let savedOptions = Data(#"{"swiftInterfaceOptions":{"printFieldOffset":true}}"#.utf8)
        let decodedOptions = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: savedOptions)
        #expect(decodedOptions.swiftInterfaceOptions.expandsMacros == false)
    }

    /// The content pane's printer and Find's reading of the corpus both take
    /// the option through `applySwitches(of:)`, so a search matches the form
    /// the pane shows.
    @Test("Expand Macros switches the printer's option of the same name")
    func expandMacrosReachesThePrinter() {
        var options = RuntimeObjectInterface.GenerationOptions()
        #expect(!RuntimeInterfaceVisibility(options).isOptionEnabled("swift.expandsMacros"))

        options.swiftInterfaceOptions.expandsMacros = true
        #expect(RuntimeInterfaceVisibility(options).isOptionEnabled("swift.expandsMacros"))
    }

    /// `full` on the command line and the MCP server show everything the
    /// binary holds, the macros' generated members included.
    @Test("the MCP options print macro expansions as the binary holds them")
    func mcpOptionsExpandMacros() {
        #expect(RuntimeObjectInterface.GenerationOptions.mcp.swiftInterfaceOptions.expandsMacros)
    }

    /// Generation Options are kept in the user's defaults; one saved by a
    /// release without the option has no key for it.
    @Test("options saved before Print Exported Declarations Only existed decode with it off")
    func optionsSavedBeforeExportedOnlyDecodeWithItOff() throws {
        let savedSwiftOptions = Data(#"{"printStrippedSymbolicItem":false,"printFieldOffset":true,"memberSortOrder":"byOffset"}"#.utf8)
        let decodedSwiftOptions = try JSONDecoder().decode(SwiftGenerationOptions.self, from: savedSwiftOptions)
        #expect(decodedSwiftOptions.printExportedDeclarationsOnly == false)
        #expect(decodedSwiftOptions.printFieldOffset == true)
        #expect(decodedSwiftOptions.memberSortOrder == .byOffset)

        let savedOptions = Data(#"{"swiftInterfaceOptions":{"printFieldOffset":true}}"#.utf8)
        let decodedOptions = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: savedOptions)
        #expect(decodedOptions.swiftInterfaceOptions.printExportedDeclarationsOnly == false)
        #expect(decodedOptions.swiftInterfaceOptions.printFieldOffset == true)
    }

    /// The one mapping the content pane's printer is configured with is the
    /// one Find reads the corpus under (`RuntimeInterfaceVisibility`).
    @Test("Print Exported Declarations Only switches the printer's option of the same name")
    func exportedOnlyReachesThePrinter() {
        var options = RuntimeObjectInterface.GenerationOptions()
        #expect(!RuntimeInterfaceVisibility(options).isOptionEnabled("swift.printExportedDeclarationsOnly"))

        options.swiftInterfaceOptions.printExportedDeclarationsOnly = true
        #expect(RuntimeInterfaceVisibility(options).isOptionEnabled("swift.printExportedDeclarationsOnly"))
    }

    @Test("custom initialization")
    func customInit() {
        let options = SwiftGenerationOptions(
            printStrippedSymbolicItem: false,
            printFieldOffset: true,
            printExpandedFieldOffset: true,
            printVTableOffset: true,
            printPWTOffset: true,
            printMemberAddress: true,
            printTypeLayout: true,
            printEnumLayout: true,
            synthesizeOpaqueType: true,
            memberSortOrder: .byOffset
        )
        #expect(options.printStrippedSymbolicItem == false)
        #expect(options.printFieldOffset == true)
        #expect(options.printExpandedFieldOffset == true)
        #expect(options.printVTableOffset == true)
        #expect(options.printPWTOffset == true)
        #expect(options.printMemberAddress == true)
        #expect(options.printTypeLayout == true)
        #expect(options.printEnumLayout == true)
        #expect(options.synthesizeOpaqueType == true)
        #expect(options.memberSortOrder == .byOffset)
    }

    @Test("Equatable conformance")
    func equatable() {
        let a = SwiftGenerationOptions.default
        let b = SwiftGenerationOptions.default
        #expect(a == b)

        let c = SwiftGenerationOptions(printFieldOffset: true)
        #expect(a != c)
    }

    @Test("Codable round-trip")
    func codable() throws {
        let original = SwiftGenerationOptions(
            printStrippedSymbolicItem: false,
            printFieldOffset: true,
            printMemberAddress: true,
            memberSortOrder: .byOffset
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SwiftGenerationOptions.self, from: data)
        #expect(decoded == original)
    }

    // MARK: - Break Long Types (proposal multiline-type-formatting)

    @Test("default options leave long types on one line")
    func defaultOptionsLeaveLongTypesOnOneLine() {
        let options = SwiftGenerationOptions.default
        #expect(options.breaksLongTypes == false)
        #expect(options.maximumLineWidth == 100)
        #expect(options.multilineTypeFormatting == nil)
    }

    /// Generation Options are kept in the user's defaults, and an engine in
    /// another process decodes them from the interface command; neither a
    /// saved set nor an older peer's has the keys.
    @Test("options saved before Break Long Types existed decode with it off")
    func optionsSavedBeforeBreakLongTypesExistedDecodeWithItOff() throws {
        let savedSwiftOptions = Data(#"{"printFieldOffset":true,"expandsMacros":true}"#.utf8)
        let decodedSwiftOptions = try JSONDecoder().decode(SwiftGenerationOptions.self, from: savedSwiftOptions)
        #expect(decodedSwiftOptions.breaksLongTypes == false)
        #expect(decodedSwiftOptions.maximumLineWidth == 100)
        #expect(decodedSwiftOptions.expandsMacros == true)
    }

    @Test("Break Long Types derives the formatting with the stored width")
    func breakLongTypesDerivesTheFormattingWithTheStoredWidth() {
        var options = SwiftGenerationOptions.default
        options.maximumLineWidth = 80
        #expect(options.multilineTypeFormatting == nil)

        options.breaksLongTypes = true
        #expect(options.multilineTypeFormatting?.maximumLineWidth == 80)

        options.maximumLineWidth = 0
        #expect(options.multilineTypeFormatting?.maximumLineWidth == 1)
    }

    /// `full` on the command line and the MCP server keep every declaration on
    /// one line: a client searches the text a declaration at a time.
    @Test("the MCP options leave long types on one line")
    func mcpOptionsLeaveLongTypesOnOneLine() {
        #expect(RuntimeObjectInterface.GenerationOptions.mcp.swiftInterfaceOptions.breaksLongTypes == false)
    }
}

@Suite("RuntimeObjectInterface.GenerationOptions")
struct GenerationOptionsTests {
    @Test("mcp preset has maximum information enabled")
    func mcpPreset() {
        let mcp = RuntimeObjectInterface.GenerationOptions.mcp

        // All strip options disabled
        #expect(mcp.objcHeaderOptions.stripProtocolConformance == false)
        #expect(mcp.objcHeaderOptions.stripOverrides == false)
        #expect(mcp.objcHeaderOptions.stripSynthesizedIvars == false)
        #expect(mcp.objcHeaderOptions.stripSynthesizedMethods == false)
        #expect(mcp.objcHeaderOptions.stripCtorMethod == false)
        #expect(mcp.objcHeaderOptions.stripDtorMethod == false)

        // All add options enabled
        #expect(mcp.objcHeaderOptions.addIvarOffsetComments == true)
        #expect(mcp.objcHeaderOptions.addPropertyAttributesComments == true)
        #expect(mcp.objcHeaderOptions.addMethodIMPAddressComments == true)
        #expect(mcp.objcHeaderOptions.addPropertyAccessorAddressComments == true)

        // All Swift detail options enabled
        #expect(mcp.swiftInterfaceOptions.printStrippedSymbolicItem == true)
        #expect(mcp.swiftInterfaceOptions.printFieldOffset == true)
        #expect(mcp.swiftInterfaceOptions.printExpandedFieldOffset == true)
        #expect(mcp.swiftInterfaceOptions.printVTableOffset == true)
        #expect(mcp.swiftInterfaceOptions.printPWTOffset == true)
        #expect(mcp.swiftInterfaceOptions.printMemberAddress == true)
        #expect(mcp.swiftInterfaceOptions.printTypeLayout == true)
        #expect(mcp.swiftInterfaceOptions.printEnumLayout == true)
        #expect(mcp.swiftInterfaceOptions.synthesizeOpaqueType == true)

        // C++ addresses, which nothing but this option prints
        #expect(mcp.cPlusPlusInterfaceOptions.printMemberAddress == true)

        // Every declaration, exported or not
        #expect(mcp.objcHeaderOptions.printExportedDeclarationsOnly == false)
        #expect(mcp.swiftInterfaceOptions.printExportedDeclarationsOnly == false)
    }

    @Test("default initialization uses default sub-options")
    func defaultInit() {
        let options = RuntimeObjectInterface.GenerationOptions()
        #expect(options.objcHeaderOptions == .default)
        #expect(options.swiftInterfaceOptions == .default)
        #expect(options.cPlusPlusInterfaceOptions == .default)
        #expect(options.transformer == .default)
        #expect(options.marksCommentStructure == false)
        #expect(RuntimeObjectInterface.GenerationOptions.mcp.marksCommentStructure == false)
    }

    /// Options saved, or sent by a peer, from before the C++ options and the Swift options that came
    /// with them (proposal `generation-options-completion`). The Objective-C IMP address option used
    /// to decide the C++ addresses; it does not carry over.
    @Test("options from before the C++ options decode with every one of them printing as it did, and C++ addresses off")
    func optionsFromBeforeTheCPlusPlusOptionsDecodeWithDefaults() throws {
        let olderOptions = Data(#"{"objcHeaderOptions":{"addMethodIMPAddressComments":true},"swiftInterfaceOptions":{"breaksLongTypes":true,"maximumLineWidth":120}}"#.utf8)
        let decodedOptions = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: olderOptions)
        #expect(decodedOptions.cPlusPlusInterfaceOptions.printMemberAddress == false)
        #expect(decodedOptions.objcHeaderOptions.addMethodIMPAddressComments == true)
        let swiftOptions = decodedOptions.swiftInterfaceOptions
        #expect(swiftOptions.maximumLineWidth == 120)
        #expect(swiftOptions.printExportStatus == false)
        #expect(swiftOptions.printPrivateDeclarationSourceFiles == false)
        #expect(swiftOptions.resolvesMovedTypeModules == false)
        #expect(swiftOptions.usesModuleSelectors == false)
        #expect(swiftOptions.usesExistentialAny == true)
        #expect(swiftOptions.protocolRequirementPlacement == .protocolWhereClause)
    }

    /// The options a peer that predates the comment structure sends with its
    /// interface requests, and the ones saved before it existed.
    @Test("options without the comment structure key decode with it off, and a request for it says so")
    func optionsWithoutCommentStructureDecodeWithItOff() throws {
        let olderOptions = Data(#"{"swiftInterfaceOptions":{"printFieldOffset":true}}"#.utf8)
        let decodedOptions = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: olderOptions)
        #expect(decodedOptions.marksCommentStructure == false)

        var requestingOptions = RuntimeObjectInterface.GenerationOptions()
        requestingOptions.marksCommentStructure = true
        let encodedRequest = try JSONEncoder().encode(requestingOptions)
        let decodedRequest = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: encodedRequest)
        #expect(decodedRequest.marksCommentStructure == true)
        #expect(decodedRequest != RuntimeObjectInterface.GenerationOptions(), "two requests that differ only in it must not share an interface cache entry")
    }

    @Test("Codable round-trip")
    func codable() throws {
        let original = RuntimeObjectInterface.GenerationOptions.mcp
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RuntimeObjectInterface.GenerationOptions.self, from: data)
        #expect(decoded.objcHeaderOptions == original.objcHeaderOptions)
        #expect(decoded.swiftInterfaceOptions == original.swiftInterfaceOptions)
        #expect(decoded.cPlusPlusInterfaceOptions == original.cPlusPlusInterfaceOptions)
    }
}
