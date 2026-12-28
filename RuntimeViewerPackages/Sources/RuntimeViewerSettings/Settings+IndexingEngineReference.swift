import Foundation
import RuntimeViewerCore

extension Settings.Indexing.EngineReference {
    /// A reference to `engine`, under the names it carries now.
    public init(engine: RuntimeEngine) {
        self.init(
            key: Self.key(for: engine),
            name: engine.source.description,
            hostName: engine.hostInfo.hostName
        )
    }

    /// A reference to the engine with `key`, stored without the engine's names: under the name the
    /// key itself tells, or none, where a list shows the key instead.
    init(namedAfterKey key: String) {
        let name: String? = if key.hasPrefix(Self.processKeyPrefix) {
            String(key.dropFirst(Self.processKeyPrefix.count))
        } else if key.hasPrefix(Self.scopeKeyPrefix) {
            RuntimeBookmarkScope.Identity(rawValue: String(key.dropFirst(Self.scopeKeyPrefix.count)))?.displayName
        } else {
            nil
        }
        self.init(key: key, name: name ?? "", hostName: "")
    }

    /// The key an always-index entry matches `engine` by.
    ///
    /// The engine's bookmark scope wherever that scope survives the peer
    /// relaunching, which is everywhere but a process attached on this Mac:
    /// its scope carries the process identifier, so a key built from it would
    /// stop matching the next time the process is launched, and the entry
    /// would keep a reference no engine can ever answer to again. Such a
    /// process is matched by its name instead, so every process of that name
    /// shares the choice. Bookmarks must never be keyed that way, since two
    /// same-named processes may not share their bookmarks; a filter the user
    /// writes wants exactly that.
    ///
    /// The two kinds of key carry different prefixes, so a process name can
    /// never pass for a scope.
    public static func key(for engine: RuntimeEngine) -> String {
        if case .identified(let identity) = engine.bookmarkScope, identity.carriesProcessIdentifier {
            return processKeyPrefix + engine.source.description
        }
        return scopeKeyPrefix + engine.bookmarkScope.bookmarkKey
    }

    private static let scopeKeyPrefix = "scope:"

    private static let processKeyPrefix = "process:"
}

extension RuntimeBookmarkScope.Identity {
    /// Whether the identity is a process identifier, which changes every time
    /// the process is launched.
    ///
    /// Only an attached process on this Mac is identified that way, over XPC
    /// or over a local socket. The other XPC identity, Mac Catalyst's, is a
    /// fixed name.
    fileprivate var carriesProcessIdentifier: Bool {
        switch self {
        case .remote(let identifier, _), .localSocket(let identifier, _):
            return Int32(identifier) != nil
        case .local, .injectedTCP, .directTCP, .bonjour, .file, .frameworkInstance, .driverKitCache, .kernelCache, .exclaveKitCache:
            return false
        }
    }
}
