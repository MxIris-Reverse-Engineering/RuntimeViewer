public import Foundation

extension RuntimeSource {
    /// The business role in the communication.
    ///
    /// - Note: This represents the **business role**, not the socket role.
    ///   For local socket connections, socket roles are inverted due to sandbox restrictions.
    ///   See `RuntimeLocalSocketConnection` documentation for details.
    public enum Role: Sendable, Codable, Equatable {
        /// The client role: sends requests and receives responses.
        case client
        /// The server role: receives requests and sends responses.
        case server

        public var isClient: Bool { self == .client }
        public var isServer: Bool { self == .server }
    }

    /// A unique identifier for a runtime connection endpoint.
    public struct Identifier: Sendable, Hashable, Codable, RawRepresentable, ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(stringLiteral value: StringLiteralType) {
            self.init(rawValue: value)
        }
    }
}

extension RuntimeSource.Identifier {
    /// The Mac Catalyst helper's XPC identity.
    ///
    /// Lives here rather than in `RuntimeViewerCatalystExtensions` because the
    /// connection layer keys a decision on it: an XPC server carrying this
    /// identity must not announce itself to the injected-endpoint registry —
    /// see `RuntimeXPCMachServiceServerConnection.shouldAnnounceListenerEndpoint(identifier:)`.
    public static let macCatalyst: Self = "com.RuntimeViewer.RuntimeSource.MacCatalyst"
}

/// Represents different sources for runtime inspection.
///
/// `RuntimeSource` defines the various ways to connect to a runtime environment
/// for inspection, whether it's local, remote via XPC, over the network via Bonjour,
/// or through local socket for code injection scenarios.
///
/// ## Source Types
///
/// Five name a transport and carry a role: `remote` (XPC through the helper
/// daemon, same machine), `bonjour` (network discovery, a device to a Mac),
/// `localSocket` (TCP localhost, injected into a sandboxed app), `injectedTCP`
/// (a device payload dialing the address the host gave it) and `directTCP`
/// (a known host:port). Six name an identity and carry none — `local` (this
/// Mac), `file`, `frameworkInstance`, `driverKitCache`, `kernelCache` and
/// `exclaveKitCache` — and a credential decides whether and where another
/// process does their work.
///
/// ## Local Socket: Business Role vs Socket Role
///
/// For `localSocket`, the `role` refers to the **business role** (who sends queries
/// vs who handles them), NOT the socket role:
///
/// | Role | Business Role | Socket Role | Used By |
/// |------|---------------|-------------|---------|
/// | `.client` | Client (queries) | **Server** (bind/listen) | Main app |
/// | `.server` | Server (handles) | **Client** (connect) | Injected code |
///
/// This inversion, which `injectedTCP` shares, is there because sandboxed code cannot `bind()`.
/// See `RuntimeLocalSocketConnection` documentation for detailed explanation.
public enum RuntimeSource: Sendable, CustomStringConvertible, Codable {
    /// Local runtime inspection (same process).
    case local

    /// Remote runtime via XPC Mach service.
    ///
    /// - Parameters:
    ///   - name: Display name for the connection.
    ///   - identifier: XPC service identifier.
    ///   - role: Whether this endpoint is client or server.
    case remote(name: String, identifier: Identifier, role: Role)

    /// Network connection via Bonjour discovery.
    ///
    /// - Parameters:
    ///   - name: Display name for the connection / service name to advertise.
    ///   - identifier: Unique identifier for this endpoint.
    ///   - role: Whether this endpoint is client or server.
    case bonjour(name: String, identifier: Identifier, role: Role)

    /// Local socket connection for code injection scenarios.
    ///
    /// The `role` represents the **business role**, not the socket role.
    /// Socket roles are inverted due to sandbox restrictions:
    /// - `.client` uses a socket **server** (main app has bind permission)
    /// - `.server` uses a socket **client** (injected code in sandboxed app)
    ///
    /// - Parameters:
    ///   - name: Display name for the connection.
    ///   - identifier: Shared identifier for port calculation.
    ///   - role: Whether this endpoint is client or server.
    case localSocket(name: String, identifier: Identifier, role: Role)

    /// Direct TCP connection to a known host and port.
    ///
    /// Unlike Bonjour connections, this doesn't require `NSBonjourServices` or
    /// `NSLocalNetworkUsageDescription` - just the server's IP address and port.
    ///
    /// - Parameters:
    ///   - name: Display name for the connection.
    ///   - host: The hostname or IP address (nil for server).
    ///   - port: The port number (0 for auto-assign on server).
    ///   - role: Whether this endpoint is client or server.
    case directTCP(name: String, host: String?, port: UInt16, role: Role)

    /// A payload injected into a process on another machine, connecting *out* to
    /// the host that injected it.
    ///
    /// This is `localSocket` with the address unpinned, and it exists for one
    /// measured reason: on a real iOS device the payload inherits the target
    /// process's sandbox, and the kernel denies `network-bind` to most iOS
    /// daemons — four of seven targets measured on one device. So the payload
    /// cannot listen, and the inversion `localSocket` already performs is the
    /// only shape that works; all that was missing is that `localSocket` dials
    /// `127.0.0.1`, which does not reach the host from a device.
    ///
    /// | Role | Business role | Socket role | Runs in |
    /// |------|---------------|-------------|---------|
    /// | `.client` | Client (queries) | **Server** (bind/listen) | The host, Runtime Viewer |
    /// | `.server` | Server (handles) | **Client** (connect) | The injected payload |
    ///
    /// Not ``directTCP``, whose roles are *not* inverted: its server binds, and
    /// binding is precisely what the target's sandbox refuses.
    ///
    /// - Parameters:
    ///   - name: Display name for the connection.
    ///   - host: The host's address, as reached from the device. Carried by both
    ///     sides, and not optional: the business client binds exactly this
    ///     address rather than every interface, so an address the device could
    ///     not have reached fails loudly at the host instead of silently at the
    ///     payload.
    ///   - port: The port the host listens on. Chosen by the host and handed to
    ///     the payload, not derived from the identifier the way `localSocket`'s
    ///     is — the two sides here cannot agree on a hash, because the host must
    ///     be listening before the payload exists.
    ///   - identifier: The claim token the host issued for this injection.
    ///   - role: Whether this endpoint is business client or business server.
    case injectedTCP(name: String, host: String, port: UInt16, identifier: Identifier, role: Role)

    /// A Mach-O file, a bundle or a dyld shared cache on disk, read without
    /// running it — file mode.
    ///
    /// The identity is `url` alone, standardized when the file is opened;
    /// `name` is what menus show, and like every other case's it takes no part
    /// in equality. Where the file's dependencies come from and which slice of
    /// a fat file is read are configuration, not identity, and travel to the
    /// process reading it in its launch payload instead.
    ///
    /// No transport and no role: an engine on this source reads the file in its
    /// own process, or — in the app — forwards to the process that does, which
    /// a credential names.
    case file(name: String, url: URL)

    /// Frameworks the user loaded into an instance of the framework service of
    /// their own — Load Frameworks. Unlike a file's, these are loaded and run:
    /// the instance `dlopen`s them, constructors and all.
    ///
    /// The identity is `identifier` alone — every Load Frameworks starts an
    /// instance of its own, the same frameworks included; `name` is what menus
    /// show, and `frameworkURL`, the first framework chosen, is what bookmarks
    /// are filed under. No transport and no role: in the app an engine on this
    /// source forwards to the instance, which a credential names.
    case frameworkInstance(name: String, frameworkURL: URL, identifier: Identifier)

    /// This Mac's DriverKit dyld shared cache, read from disk without running
    /// any DriverKit process.
    ///
    /// No transport and no role: in the app an engine on this source forwards
    /// to a dedicated instance of the file service (woken on demand and
    /// suspended when idle), while a standalone command-line host reads the
    /// cache in-process.
    case driverKitCache

    /// This Mac's active boot kernelcache, read from disk without running
    /// kernel code. Available only in official builds carrying MachOKernelCache.
    ///
    /// No transport and no role: in the app an engine on this source forwards
    /// to a dedicated instance of the file service (woken on demand and
    /// suspended when idle), while a standalone command-line host reads the
    /// cache in-process.
    case kernelCache

    /// This Mac's ExclaveKit dyld shared cache, read from disk without running
    /// any ExclaveKit process. Available only in official builds carrying
    /// MachOExclaveKit on Macs with a host ExclaveOS Cryptex volume.
    ///
    /// No transport and no role: in the app an engine on this source forwards
    /// to a dedicated instance of the file service (woken on demand and
    /// suspended when idle), while a standalone command-line host reads the
    /// cache in-process.
    case exclaveKitCache

    public var description: String {
        switch self {
        case .local: return "My Mac"
        case .remote(let name, _, _): return name
        case .bonjour(let name, _, _): return name
        case .localSocket(let name, _, _): return name
        case .directTCP(let name, _, _, _): return name
        case .injectedTCP(let name, _, _, _, _): return name
        case .file(let name, _): return name
        case .frameworkInstance(let name, _, _): return name
        case .driverKitCache: return "My Mac (DriverKit)"
        case .kernelCache: return "My Mac (Kernel)"
        case .exclaveKitCache: return "My Mac (ExclaveKit)"
        }
    }

    public var isRemote: Bool {
        switch self {
        case .local: return false
        default: return true
        }
    }

    public var remoteRole: Role? {
        switch self {
        case .local, .file, .frameworkInstance, .driverKitCache, .kernelCache, .exclaveKitCache: return nil
        case .remote(_, _, let role),
             .bonjour(_, _, let role),
             .localSocket(_, _, let role),
             .directTCP(_, _, _, let role),
             .injectedTCP(_, _, _, _, let role):
            return role
        }
    }

    /// Returns `true` if this source uses XPC for communication.
    /// XPC connections cannot be reconnected due to SwiftyXPC limitations,
    /// they must be destroyed and recreated instead.
    public var isXPC: Bool {
        switch self {
        case .remote: return true
        default: return false
        }
    }
}

extension RuntimeSource: Equatable {
    public static func == (leftSource: RuntimeSource, rightSource: RuntimeSource) -> Bool {
        switch (leftSource, rightSource) {
        case (.local, .local):
            return true
        case (.remote(_, let leftIdentifier, let leftRole), .remote(_, let rightIdentifier, let rightRole)):
            return leftIdentifier == rightIdentifier && leftRole == rightRole
        case (.bonjour(_, let leftIdentifier, let leftRole), .bonjour(_, let rightIdentifier, let rightRole)):
            return leftIdentifier == rightIdentifier && leftRole == rightRole
        case (.localSocket(_, let leftIdentifier, let leftRole), .localSocket(_, let rightIdentifier, let rightRole)):
            return leftIdentifier == rightIdentifier && leftRole == rightRole
        case (.directTCP(_, let leftHost, let leftPort, let leftRole), .directTCP(_, let rightHost, let rightPort, let rightRole)):
            return leftHost == rightHost && leftPort == rightPort && leftRole == rightRole
        case (.injectedTCP(_, let leftHost, let leftPort, let leftIdentifier, let leftRole), .injectedTCP(_, let rightHost, let rightPort, let rightIdentifier, let rightRole)):
            return leftHost == rightHost && leftPort == rightPort && leftIdentifier == rightIdentifier && leftRole == rightRole
        case (.file(_, let leftURL), .file(_, let rightURL)):
            return leftURL == rightURL
        case (.frameworkInstance(_, _, let leftIdentifier), .frameworkInstance(_, _, let rightIdentifier)):
            return leftIdentifier == rightIdentifier
        case (.driverKitCache, .driverKitCache):
            return true
        case (.kernelCache, .kernelCache):
            return true
        case (.exclaveKitCache, .exclaveKitCache):
            return true
        default:
            return false
        }
    }
}

extension RuntimeSource: Hashable {
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .local:
            hasher.combine(0)
        case .remote(_, let identifier, let role):
            hasher.combine(1)
            hasher.combine(identifier)
            hasher.combine(role)
        case .bonjour(_, let identifier, let role):
            hasher.combine(2)
            hasher.combine(identifier)
            hasher.combine(role)
        case .localSocket(_, let identifier, let role):
            hasher.combine(3)
            hasher.combine(identifier)
            hasher.combine(role)
        case .directTCP(_, let host, let port, let role):
            hasher.combine(4)
            hasher.combine(host)
            hasher.combine(port)
            hasher.combine(role)
        case .injectedTCP(_, let host, let port, let identifier, let role):
            hasher.combine(5)
            hasher.combine(host)
            hasher.combine(port)
            hasher.combine(identifier)
            hasher.combine(role)
        case .file(_, let url):
            hasher.combine(6)
            hasher.combine(url)
        case .frameworkInstance(_, _, let identifier):
            hasher.combine(7)
            hasher.combine(identifier)
        case .driverKitCache:
            hasher.combine(8)
        case .kernelCache:
            hasher.combine(9)
        case .exclaveKitCache:
            hasher.combine(10)
        }
    }
}

extension RuntimeSource {
    /// Whether an engine on this source may be advertised to mirror peers.
    ///
    /// **This is a wire-compatibility rule, not a policy about usefulness.**
    /// `engineList` sends `[RuntimeRemoteEngineDescriptor]` as one array, each
    /// carrying its engine's source, and the source's `Codable` is synthesized
    /// — so a case added here encodes as a key an older peer has no match for,
    /// and that peer's decode of the *whole array* throws. Its heartbeat then
    /// counts the failure as a dead link and stops the engine, so it loses
    /// every engine mirrored from this Mac, not just the one it could not read.
    /// Already-shipped peers cannot be fixed, which leaves the sending side.
    ///
    /// So a new case starts out **not** mirrorable, and becomes mirrorable only
    /// once peers that can read it are the only ones left.
    /// `injectedTCP` is the case this rule was written for: it was added after
    /// mirroring shipped, so every released peer fails on it. Mirroring an
    /// injected device process was never a verified path anyway — the engine is
    /// reachable through its device's own engine, which peers can already see.
    public var isMirrorableToPeers: Bool {
        switch self {
        case .local, .remote, .bonjour, .localSocket, .directTCP:
            return true
        // `file` for the same reason, and because a file is opened by the app
        // that shows it: another Mac has no use for the engine, and reading the
        // file there would need the file.
        // `frameworkInstance` too: the frameworks run in an instance this app
        // started for one of its windows, and end with it.
        // `driverKitCache`, `kernelCache` and `exclaveKitCache` too: new cases,
        // unreadable by already-shipped peers.
        case .injectedTCP, .file, .frameworkInstance, .driverKitCache, .kernelCache, .exclaveKitCache:
            return false
        }
    }

    /// A stable string identifier for this runtime source, suitable for use as a notification or storage key.
    public var identifier: String {
        switch self {
        case .local:
            return "local"
        case .remote(_, let id, _):
            return id.rawValue
        case .bonjour(_, let id, let role):
            // Keyed by the identifier, never the name: a Bonjour client's name
            // is the peer's *process* display name, which two processes on one
            // device can share. The identifier carries the process-level key.
            return role.isClient ? "bonjour.\(id.rawValue)" : "bonjourServer.\(id.rawValue)"
        case .localSocket(_, let id, let role):
            return role.isClient ? id.rawValue : "localSocketServer.\(id.rawValue)"
        case .directTCP(let name, let host, let port, let role):
            return role.isClient ? "tcp.\(name).\(host ?? "").\(port)" : "tcpServer.\(name).\(port)"
        case .injectedTCP(_, _, _, let claimToken, let role):
            // Prefixed on both sides, unlike `localSocket`, whose business
            // client returns the bare identifier because a caller parses a pid
            // back out of it. Nothing parses this one — it is a claim token.
            return role.isClient ? "injectedTCP.\(claimToken.rawValue)" : "injectedTCPServer.\(claimToken.rawValue)"
        case .file(_, let url):
            return "file.\(url.path)"
        case .frameworkInstance(_, _, let identifier):
            return "frameworkInstance.\(identifier.rawValue)"
        case .driverKitCache:
            return "driverKitCache"
        case .kernelCache:
            return "kernelCache"
        case .exclaveKitCache:
            return "exclaveKitCache"
        }
    }
}
