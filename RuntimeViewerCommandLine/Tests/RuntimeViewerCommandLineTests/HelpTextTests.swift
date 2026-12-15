import ArgumentParser
import Testing
@testable import RuntimeViewerCommandLineInterface

/// What `--help` prints for every subcommand, hidden ones and hidden options
/// included. `swift-section` no longer has the `functions` and `disassemble`
/// commands the help once compared its output with: they moved, with the
/// cross-reference analysis, into the private swift-disassembler (proposal
/// `cross-references-official-builds-only`), so the help names no
/// `swift-section` command.
@Suite("Command-line help text")
struct HelpTextTests {
    /// The root command and every subcommand below it, depth first.
    private static func allCommands(from command: any ParsableCommand.Type = RuntimeViewerCommandLineTool.self) -> [any ParsableCommand.Type] {
        [command] + command.configuration.subcommands.flatMap { allCommands(from: $0) }
    }

    @Test("No subcommand's help — abstract, discussion or argument help — names swift-section")
    func helpNamesNoSwiftSectionCommand() {
        let commands = Self.allCommands()
        let commandNames = Set(commands.map { $0._commandName })
        // The walk has to reach the subcommands that once named it.
        #expect(commandNames.isSuperset(of: ["functions", "disassemble", "status"]), "\(commandNames.sorted())")
        for command in commands {
            let help = RuntimeViewerCommandLineTool.helpMessage(for: command, includeHidden: true, columns: 10_000)
            #expect(!help.contains("swift-section"), "\(command._commandName):\n\(help)")
        }
    }
}
