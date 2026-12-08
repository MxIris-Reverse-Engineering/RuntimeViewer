import Foundation
@testable import RuntimeViewerCore
@testable import RuntimeViewerCrossReferences

/// The wire names `RuntimeCrossReferences.install()` puts on a connection,
/// read off a connection set up the way every serving process sets one up:
/// the shared handlers, less Core's built-in ones. This test target links no
/// other command extension, so what is left is this module's.
///
/// The suites compare their own tables against this set rather than against
/// a list of their own, so a command added to `install()` and to nothing else
/// fails them.
enum InstalledCrossReferenceCommands {
    /// Every name installed past Core's built-in commands, in installation
    /// order; a name installed twice would appear twice.
    static func installedNames() -> [String] {
        RuntimeCrossReferences.install()

        let connection = RecordingConnection()
        RuntimeEngine.registerSharedHandlers(on: connection, engine: RuntimeEngine(source: .local))

        let builtInRegistrar = RuntimeEngineCommandRegistrar(connection: RecordingConnection(), engine: RuntimeEngine(source: .local))
        RuntimeEngine.registerBuiltInHandlers(into: builtInRegistrar)

        return connection.installedNames.filter { !builtInRegistrar.installedCommandNames.contains($0) }
    }
}
