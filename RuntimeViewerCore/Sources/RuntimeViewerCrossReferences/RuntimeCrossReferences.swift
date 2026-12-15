import RuntimeViewerCore

/// Cross references — what a function calls, who calls it, which functions
/// use a type — read from the
/// arm64 machine code of the images an engine's process maps, as a
/// RuntimeEngine command extension.
///
/// Like `RuntimeViewerInjection`, this lives outside `RuntimeViewerCore`: the
/// analysis is swift-disassembler's `CrossReferenceAnalysis`, and Core knows
/// nothing about it — not the wire types, not the command names. Evolution
/// proposals `cross-references` and `cross-references-official-builds-only`.
///
/// The module has two layers. The wire types, the command names and structs,
/// the engine's client methods and `install()` are compiled in every build;
/// the analysis (`Analysis/`), which needs the private swift-disassembler
/// package, only with the `SwiftDisassembler` trait, which official builds
/// turn on. ``isAvailable`` tells the two apart.
public enum RuntimeCrossReferences {
    /// Whether this build carries the cross-reference analysis.
    ///
    /// Official builds do; a build from the public sources does not, and then
    /// nothing installs the commands and every client method throws
    /// ``RuntimeCrossReferenceError/unavailableInThisBuild`` without asking the
    /// engine. An engine of an official build can still answer that it cannot
    /// serve cross references (a file, a peer built before them).
    #if SwiftDisassembler
    public static let isAvailable = true
    #else
    public static let isAvailable = false
    #endif

    /// Installs the cross-reference commands into the engine command table.
    ///
    /// **Every process that serves an engine and links this module calls this
    /// once, at its entry point, before any engine connects** — the same rule,
    /// and for the same reason, as `RuntimeInjection.install(service:)`: an
    /// engine whose process skipped it has no handler for these commands, and
    /// a dispatch that finds no handler looks exactly like a peer built before
    /// they existed. Calling it in a process that only ever asks these
    /// commands of others is harmless; it is idempotent.
    ///
    /// In a build without the analysis (``isAvailable`` is `false`) it installs
    /// nothing: the process then answers no cross-reference command, which a
    /// host reads as a source that cannot serve them.
    public static func install() {
        #if SwiftDisassembler
        RuntimeEngine.addCommandExtension(named: commandExtensionName) { registrar in
            registrar.register(CalleesCommand.self)
            registrar.registerProgress(CallersCommand.self)
            registrar.registerProgress(TypeReferencesCommand.self)
            registrar.registerProgress(PrepareCommand.self)
            registrar.register(SetPreparedByteLimitCommand.self)
            registrar.register(PreparedByteCountCommand.self)
            registrar.register(SymbolicateCommand.self)
            registrar.register(LocateSymbolCommand.self)
            registrar.register(FunctionsCommand.self)
            registrar.register(DisassembleCommand.self)
        }
        #endif
    }

    #if SwiftDisassembler
    /// Identity for the command table's idempotence check. Not a wire value —
    /// the wire names are in `RuntimeCrossReferences+CommandNames.swift`.
    private static let commandExtensionName = "RuntimeViewerCrossReferences"
    #endif
}
