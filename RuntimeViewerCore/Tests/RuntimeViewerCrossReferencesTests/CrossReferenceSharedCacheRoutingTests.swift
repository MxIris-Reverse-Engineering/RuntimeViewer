import Testing
import Foundation
@testable import RuntimeViewerCore
@testable import RuntimeViewerCrossReferences

/// How an engine that borrows shared cache images routes this module's
/// commands: a question about one image goes to the image's owner, a scan of
/// every indexed image is answered by the engine and its owners together, and
/// the rest stay with the engine asked. As with Core's own commands in
/// `SharedCacheRoutingDeclarationTests`, a command `install()` puts on a
/// connection without a declaration here fails, instead of being answered by
/// the wrong process.
@Suite("Cross-reference commands and shared cache owners")
struct CrossReferenceSharedCacheRoutingTests {
    private static let imagePath = "/usr/lib/libobjc.A.dylib"

    private static let object = RuntimeObject(name: "NSObject", displayName: "NSObject", kind: .objc(.type(.class)), imagePath: imagePath, children: [])

    /// Who answers a command for an engine that borrows shared cache images.
    enum Routing: Sendable {
        /// The owner of the image it is about, when it is a borrowed image.
        case subjectImageOwner
        /// The engine and its owners together, each for its own images: a
        /// question about every image the engine has indexed.
        case everyParticipant
        /// The engine it was sent to: a question about its serving process.
        case servingEngine
    }

    struct Declaration: Sendable, CustomTestStringConvertible {
        let commandName: String
        let routing: Routing
        let subjectImagePath: String?
        let spansImages: Bool

        init<Command: RuntimeEngineCommand>(_ command: Command, _ routing: Routing) {
            self.commandName = Command.commandName
            self.routing = routing
            self.subjectImagePath = command.subjectImagePath
            self.spansImages = command is any RuntimeEngineSpanningCommand || command is any RuntimeEngineSpanningProgressCommand
        }

        var testDescription: String {
            commandName
        }
    }

    static let declarations: [Declaration] = [
        // A function's callees are its image's owner's to decode; a selector
        // names no image.
        Declaration(RuntimeCrossReferences.CalleesCommand(subject: .function(imagePath: imagePath, address: 0x1000), options: .init()), .subjectImageOwner),
        Declaration(RuntimeCrossReferences.CalleesCommand(subject: .selector("init"), options: .init()), .servingEngine),
        // A scan of one image goes to that image's owner; a scan of every
        // indexed image spans the engine and its owners.
        Declaration(RuntimeCrossReferences.CallersCommand(subject: .selector("init"), scope: .image(path: imagePath), options: .init()), .subjectImageOwner),
        Declaration(RuntimeCrossReferences.CallersCommand(subject: .selector("init"), scope: .indexedImages, options: .init()), .everyParticipant),
        Declaration(RuntimeCrossReferences.TypeReferencesCommand(object: object, scope: .image(path: imagePath), options: .init()), .subjectImageOwner),
        Declaration(RuntimeCrossReferences.TypeReferencesCommand(object: object, scope: .indexedImages, options: .init()), .everyParticipant),
        // Preparing an image is its owner's work; the prepared memory is each
        // serving process's own.
        Declaration(RuntimeCrossReferences.PrepareCommand(imagePath: imagePath, options: .init(residentByteLimit: 0)), .subjectImageOwner),
        Declaration(RuntimeCrossReferences.SetPreparedByteLimitCommand(byteLimit: 0), .servingEngine),
        Declaration(RuntimeCrossReferences.PreparedByteCountCommand(), .servingEngine),
        // Symbolicating an image's addresses is its owner's work; without an
        // image, and locating a symbol, the serving process answers alone.
        Declaration(RuntimeCrossReferences.SymbolicateCommand(addresses: [0x1000], imagePath: imagePath), .subjectImageOwner),
        Declaration(RuntimeCrossReferences.SymbolicateCommand(addresses: [0x1000], imagePath: nil), .servingEngine),
        Declaration(RuntimeCrossReferences.LocateSymbolCommand(name: "_objc_release"), .servingEngine),
        // Listing an image's functions and disassembling one of them are the
        // image's owner's work.
        Declaration(RuntimeCrossReferences.FunctionsCommand(imagePath: imagePath, options: .init()), .subjectImageOwner),
        Declaration(RuntimeCrossReferences.DisassembleCommand(function: .name("_objc_release"), imagePath: imagePath), .subjectImageOwner),
    ]

    @Test(
        "Every cross-reference command install() puts on a connection declares how it is routed",
        .enabled(if: RuntimeCrossReferences.isAvailable, "a build without the analysis installs nothing")
    )
    func everyInstalledCommandIsDeclared() {
        #expect(Set(Self.declarations.map(\.commandName)) == Set(InstalledCrossReferenceCommands.installedNames()))
    }

    @Test("A command about one image names that image, a command about every image spans the participants, and the rest do neither", arguments: declarations)
    func declarationMatchesTheRouting(declaration: Declaration) {
        switch declaration.routing {
        case .subjectImageOwner:
            #expect(declaration.subjectImagePath == Self.imagePath)
        case .everyParticipant:
            #expect(declaration.subjectImagePath == nil)
            #expect(declaration.spansImages)
        case .servingEngine:
            #expect(declaration.subjectImagePath == nil)
            #expect(!declaration.spansImages)
        }
    }
}
