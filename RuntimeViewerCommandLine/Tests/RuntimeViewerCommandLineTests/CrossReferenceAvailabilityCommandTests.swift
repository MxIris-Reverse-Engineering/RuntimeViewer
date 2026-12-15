import ArgumentParser
import Foundation
import RuntimeViewerCore
import RuntimeViewerCrossReferences
import Testing
@testable import RuntimeViewerCommandLineInterface

/// The six cross-reference subcommands in the two builds: an official build
/// lists them in its help, a build from the public sources leaves them out
/// and fails each one with `crossReferencesUnavailable` (proposal
/// `cross-references-official-builds-only`).
@Suite("Cross-reference commands by build", .serialized)
struct CrossReferenceAvailabilityCommandTests {
    private static let crossReferenceSubcommands: [any ParsableCommand.Type] = [
        RuntimeViewerCommandLineTool.Callers.self,
        RuntimeViewerCommandLineTool.Callees.self,
        RuntimeViewerCommandLineTool.References.self,
        RuntimeViewerCommandLineTool.Symbolicate.self,
        RuntimeViewerCommandLineTool.Functions.self,
        RuntimeViewerCommandLineTool.Disassemble.self,
    ]

    private static let crossReferenceSubcommandNames = ["callers", "callees", "references", "symbolicate", "functions", "disassemble"]

    /// The first word of every line of the root help's subcommand list.
    private static func listedSubcommandNames() -> Set<String> {
        let help = RuntimeViewerCommandLineTool.helpMessage(columns: 400)
        guard let subcommandsHeading = help.range(of: "SUBCOMMANDS:") else { return [] }
        let listedLines = help[subcommandsHeading.upperBound...].split(separator: "\n")
        return Set(listedLines.compactMap { line in
            line.hasPrefix("  ") ? line.split(separator: " ").first.map(String.init) : nil
        })
    }

    @Test("A build without the analysis leaves the six cross-reference subcommands out of the help, and keeps the others", .enabled(if: !RuntimeCrossReferences.isAvailable))
    func crossReferenceSubcommandsAreHiddenFromHelpWhenUnavailable() {
        #expect(Self.crossReferenceSubcommandNames == Self.crossReferenceSubcommands.map { $0._commandName })
        for subcommand in Self.crossReferenceSubcommands {
            #expect(!subcommand.configuration.shouldDisplay, "\(subcommand._commandName) is displayed")
        }
        let listed = Self.listedSubcommandNames()
        #expect(listed.isDisjoint(with: Self.crossReferenceSubcommandNames), "listed: \(listed.sorted())")
        #expect(listed.isSuperset(of: ["interface", "members", "export", "sources"]), "listed: \(listed.sorted())")
    }

    @Test("An official build lists the six cross-reference subcommands in its help", .enabled(if: RuntimeCrossReferences.isAvailable))
    func crossReferenceSubcommandsAreListedInOfficialBuilds() {
        for subcommand in Self.crossReferenceSubcommands {
            #expect(subcommand.configuration.shouldDisplay, "\(subcommand._commandName) is hidden")
        }
        let listed = Self.listedSubcommandNames()
        #expect(listed.isSuperset(of: Self.crossReferenceSubcommandNames), "listed: \(listed.sorted())")
    }

    /// The targets name nothing the engine has loaded: a build without the
    /// analysis must answer before it resolves them, or it would report
    /// typeNotFound for a query it could never run.
    @Test("A build without the analysis fails every cross-reference subcommand with crossReferencesUnavailable, saying official releases have them", .enabled(if: !RuntimeCrossReferences.isAvailable))
    func aCrossReferenceSubcommandFailsWithCrossReferencesUnavailableWhenUnavailable() async throws {
        RuntimeCrossReferences.install()
        let executor = CommandExecutor(sourceResolver: LocalSourceResolver(engine: try await TestLocalEngine.shared()))
        let commands: [Command] = [
            .callers(CallersCommand(target: "-[NSView setNeedsDisplay:]")),
            .callees(CalleesCommand(target: "_objc_storeStrong", image: TestLocalEngine.libobjcPath)),
            .typeReferences(TypeReferencesCommand(typeName: "NSView")),
            .symbolicate(SymbolicateCommand(addresses: [0x10], image: TestLocalEngine.libobjcPath)),
            .functions(FunctionsCommand(image: TestLocalEngine.libobjcPath, limit: 1)),
            .disassemble(DisassembleCommand(image: "", function: .name("_objc_storeStrong"))),
        ]
        for command in commands {
            do {
                _ = try await executor.execute(command)
                Issue.record("\(command) answered in a build without the analysis")
            } catch let failure as CommandFailure {
                #expect(failure.code == .crossReferencesUnavailable, "\(command)")
                #expect(failure.message == RuntimeCrossReferenceError.unavailableInThisBuild.localizedDescription)
                #expect(failure.message.contains("official releases"))
            }
        }
    }
}
