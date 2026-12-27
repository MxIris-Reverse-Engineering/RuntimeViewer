import Foundation

/// Constants of the client ↔ host protocol.
public enum CommandLineProtocol {
    /// Bumped whenever a message shape changes incompatibly. A client and a
    /// host that disagree do not talk; see `CommandLineHostClient.connect()`.
    ///
    /// - 1: the foundation release (local source only).
    /// - 2: `listSources` / `attach` / `detach` and their results; a version 1
    ///   host would silently drop those commands, so a version 2 client
    ///   replaces it.
    /// - 3: `callers` / `callees` / `references` / `symbolicate` and their
    ///   results, and the failure codes `targetNotFound` and
    ///   `crossReferencesUnavailable`; a version 2 host cannot decode them.
    /// - 4: `functions` and its result; a version 3 host cannot decode them.
    ///   Also `disassemble`, which version 9 took out.
    /// - 5: `disassemble`'s text style, gone with the command.
    /// - 6: the DriverKit shared cache source (`driverkit` / `SourceKind.driverKit`);
    ///   a version 5 client cannot decode `sources` listing it and a version 5
    ///   host cannot decode `--source driverkit`.
    /// - 7: the Kernel cache source (`kernel` / `SourceKind.kernel`) and C++
    ///   type inspection/export (`--include-cpp`, `cpp-class` /
    ///   `cpp-class-template` / `cpp-namespace`, `export --cpp` and
    ///   `ExportResult.cPlusPlusCount`); a version 6 client cannot decode
    ///   `sources` listing `kernel` and a version 6 host cannot decode
    ///   `--source kernel` or the C++ flags.
    /// - 8: the ExclaveKit shared cache source (`exclavekit` /
    ///   `SourceKind.exclaveKit`); a version 7 client cannot decode `sources`
    ///   listing `exclaveKit` and a version 7 host cannot decode
    ///   `--source exclavekit`.
    /// - 9: `disassemble` is gone; a version 8 client could still send it, and
    ///   a version 9 host cannot decode it.
    public static let version = 9
}

/// Version of the tool and of the host it starts.
public enum CommandLineToolVersion {
    public static let current = "0.2.0"
}

/// Who is answering on the socket.
public enum HostKind: String, Codable, Sendable, Hashable {
    /// The background process `runtime-viewer-cli host run` started.
    case standalone
    /// The RuntimeViewer app.
    case application
}

/// First message on every connection, sent by the client.
public struct Hello: Codable, Sendable, Hashable {
    public let protocolVersion: Int
    public let clientVersion: String

    public init(protocolVersion: Int = CommandLineProtocol.version, clientVersion: String = CommandLineToolVersion.current) {
        self.protocolVersion = protocolVersion
        self.clientVersion = clientVersion
    }
}

/// The host's answer to ``Hello``. Sent even when the versions differ, so the
/// client can tell an outdated host from an absent one.
public struct Welcome: Codable, Sendable, Hashable {
    public let protocolVersion: Int
    public let hostVersion: String
    public let hostKind: HostKind
    public let processIdentifier: Int32

    public init(protocolVersion: Int = CommandLineProtocol.version, hostVersion: String = CommandLineToolVersion.current, hostKind: HostKind, processIdentifier: Int32) {
        self.protocolVersion = protocolVersion
        self.hostVersion = hostVersion
        self.hostKind = hostKind
        self.processIdentifier = processIdentifier
    }
}

public enum ClientMessage: Codable, Sendable, Hashable {
    case hello(Hello)
    case command(requestIdentifier: UUID, command: Command)
    case cancel(requestIdentifier: UUID)
}

public enum HostMessage: Codable, Sendable, Hashable {
    case welcome(Welcome)
    case progress(requestIdentifier: UUID, progress: CommandProgress)
    case completed(requestIdentifier: UUID, result: CommandResult)
    case failed(requestIdentifier: UUID, failure: CommandFailure)
}
