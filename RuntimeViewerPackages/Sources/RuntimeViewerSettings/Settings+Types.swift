import Foundation
import RuntimeViewerCore
import MetaCodable

extension Settings {
    /// The appearance of the app
    /// - **system**: uses the system appearance
    /// - **dark**: always uses dark appearance
    /// - **light**: always uses light appearance
    public enum Appearances: String, Codable, Sendable {
        case system
        case light
        case dark
    }

    /// Where the toolbar shows the progress of the engine's background work, after the Xcode
    /// that shows it there — or the toolbar from before it followed Xcode.
    public enum ToolbarActivityStyle: String, Codable, CaseIterable, Sendable {
        /// The style of the Xcode for this system: ``windowTitle`` from macOS 27, ``capsule``
        /// before it. Never ``classic``.
        case automatic
        /// Xcode 26's Activity View: a capsule in the middle of the toolbar.
        case capsule
        /// Xcode 27's window title: a progress ring in place of the title's icon, with the
        /// runtime source picker in the middle of the toolbar.
        case windowTitle
        /// The toolbar RuntimeViewer had before it followed Xcode: no progress in it — the Report
        /// navigator shows it — and the runtime source as a pop-up menu before the trailing buttons.
        case classic

        /// The style this one stands for on this system: itself, unless it is ``automatic``.
        /// Never ``automatic``.
        public var resolved: ToolbarActivityStyle {
            guard self == .automatic else { return self }
            if #available(macOS 27.0, *) {
                return .windowTitle
            }
            return .capsule
        }

        public var displayName: String {
            switch self {
            case .automatic: "Automatic"
            case .capsule: "Xcode 26"
            case .windowTitle: "Xcode 27"
            case .classic: "Classic"
            }
        }
    }

    @Codable
    @MemberInit
    public struct General: Sendable {
        @Default(Settings.Appearances.system)
        public var appearance: Settings.Appearances

        /// Caps the recursion of `expandItem(_:expandChildren: true)` on
        /// double-click. Without a cap, double-clicking a root with a deep
        /// subtree (e.g. the dyld shared cache) freezes the main thread while
        /// AppKit walks every descendant.
        @Default(3)
        public var sidebarMaxExpansionDepth: Int

        /// Whether closing the last window quits the app.
        ///
        /// Off by default: the app stays resident with no window open, and a
        /// Dock icon click reopens a document window. Turning it on makes the
        /// app behave like a single-purpose utility that exits with its last
        /// window.
        @Default(false)
        public var terminatesAfterLastWindowClosed: Bool

        /// Whether launching the app, and clicking its Dock icon with no
        /// window open, shows the Welcome window — the recently opened files
        /// and the actions that open a window — instead of opening a new
        /// window on My Mac.
        ///
        /// On by default, as Xcode shows its welcome window. macOS only: the
        /// other apps have no such window.
        @Default(true)
        public var showsWelcomeWindowAtLaunch: Bool

        /// Where the toolbar shows the progress of the engine's background work. Open windows
        /// change over as soon as it changes.
        @Default(Settings.ToolbarActivityStyle.automatic)
        public var toolbarActivityStyle: Settings.ToolbarActivityStyle

        public static let `default` = Self()
    }

    @Codable
    @MemberInit
    public struct Editor: Sendable {
        // Which editor shows interfaces is not a setting: a build that carries the reconstructed
        // SourceEditor frameworks uses them, and any other build uses the built-in `NSTextView`
        // (see `SourceEditorFrameworks`). The `usesSourceEditor` switch and the
        // `sourceEditorXcodePath` choice that existed while the frameworks were loaded from Xcode
        // are gone; a settings file that still has them loads fine, because decoding skips keys
        // it does not know.

        /// Everything here drives SourceEditor only. The built-in `NSTextView` has no gutter,
        /// ribbon or minimap to turn on, so in a build without SourceEditor these are stored but
        /// not read — which is why the Settings pane disables them rather than hiding them.
        @Default(true)
        public var showsLineNumbers: Bool

        @Default(true)
        public var showsFoldingRibbon: Bool

        @Default(true)
        public var showsStickyHeaders: Bool

        /// Off by default: it is the only one of these that takes width away from the text,
        /// and the content pane is already the narrowest of three.
        @Default(false)
        public var showsMinimap: Bool

        @Default(true)
        public var showsScopeGuides: Bool

        /// Off by default — a glyph on every space is a strong preference, and Xcode ships it
        /// off too. It earns its place on deeply nested Swift declarations, where the exact
        /// indentation is what tells the nesting levels apart.
        @Default(false)
        public var showsInvisibles: Bool

        /// Draws a rule at every `// MARK:` line. On by default and harmless while the
        /// interface generator emits none — there is simply nothing to draw a rule at — so
        /// the separators appear on their own once it starts.
        @Default(true)
        public var showsMarkSeparators: Bool

        /// Draws generated comments — addresses, offsets, layouts — as tags, and lets field
        /// layouts and enum case layouts collapse. On by default: it is what makes long
        /// interfaces readable, and it changes nothing about the text that is copied or found.
        @Default(true)
        public var showsCommentTags: Bool

        /// Draws the blinking caret where a click leaves the insertion point. Off by default: an
        /// interface cannot be typed into, and a caret only suggests that it can. The insertion
        /// point is there either way — the arrow keys move it and ⇧-arrows extend a selection
        /// from it — so this decides only whether it is drawn.
        @Default(false)
        public var showsInsertionPoint: Bool

        public static let `default` = Self()
    }

    @Codable
    @MemberInit
    public struct Notifications: Sendable {
        /// Whether notifications are enabled globally
        @Default(true)
        public var isEnabled: Bool

        /// Whether to show notification when connected to a runtime engine
        @Default(true)
        public var showOnConnect: Bool

        /// Whether to show notification when disconnected from a runtime engine
        @Default(true)
        public var showOnDisconnect: Bool
        
        public static let `default` = Self()
    }

    public typealias TransformerSettings = OutputTransformer.Transformer.Configuration

    @Codable
    @MemberInit
    public struct MCP: Sendable {
        /// Whether the MCP server is enabled
        @Default(true)
        public var isEnabled: Bool

        /// Whether to use a fixed port instead of automatic assignment
        @Default(false)
        public var useFixedPort: Bool

        /// The fixed port number to use when useFixedPort is true
        @Default(9277)
        public var fixedPort: UInt16

        public static let `default` = Self()

        /// The port file name used by both the MCP HTTP server and the settings UI.
        public static let portFileName = "mcp-http-port"

        #if os(macOS)
        /// The file the MCP server writes the port it listens on to, in the
        /// application's own directory, so a Debug app and the released one
        /// running side by side never read or delete each other's.
        public static var portFileURL: URL {
            Settings.applicationDirectoryURL.appending(path: portFileName, directoryHint: .notDirectory)
        }
        #endif

        /// The name a client's MCP configuration lists the server under: a
        /// Debug build's apart from the released app's.
        #if DEBUG
        public static let serverName = "RuntimeViewer-Debug"
        #else
        public static let serverName = "RuntimeViewer"
        #endif

        /// The server's address, with `<port>` in place of a port not known.
        public static func serverURL(port: UInt16?) -> String {
            "http://127.0.0.1:\(port.map { String($0) } ?? "<port>")/mcp"
        }

        /// The JSON an MCP client is configured with to reach the server.
        public static func clientConfigurationJSON(port: UInt16?) -> String {
            """
            {
              "mcpServers": {
                "\(serverName)": {
                  "type": "http",
                  "url": "\(serverURL(port: port))"
                }
              }
            }
            """
        }
    }

    @Codable
    @MemberInit
    public struct Indexing: Sendable {
        /// Master switch. When off, no background indexing runs regardless of
        /// sub-mode toggles below.
        @Default(false)
        public var isEnabled: Bool

        /// How many images background indexing builds at the same time, across
        /// every batch of both sub-modes (Settings UI clamps to
        /// 1...processorCount). Builds in one process slow each other down,
        /// the image the user opens included, so while one is loading no new
        /// background build starts.
        @Default(4)
        public var maxConcurrency: Int

        /// Heuristic discovery: at document open / engine swap, BFS the main
        /// executable's dependency closure to `depth` levels and index every
        /// image found. Does NOT subscribe to dyld add-image notifications —
        /// images loaded after the initial sweep are not auto-indexed.
        @Codable
        @MemberInit
        public struct Heuristic: Sendable {
            /// Whether heuristic main-executable BFS is enabled.
            @Default(true)
            public var isEnabled: Bool

            /// BFS depth from the main executable (Settings UI clamps to 1...5).
            @Default(1)
            public var depth: Int

            public static let `default` = Self()
        }

        @Default(Heuristic.default)
        public var heuristic: Heuristic

        /// Whether the images a batch reaches below its roots — the main
        /// executable's dependencies, a Recursive Always Index row's — keep
        /// their index. Off, a batch that follows dependencies prepares its
        /// images for search while the corpora are on
        /// (`Settings.Search.isCorpusEnabled`): an image whose corpus derived
        /// data holds is read back without being indexed, any other is
        /// indexed, printed, stored and let go of its index. Text and member
        /// searches still find them; Open Quickly's object search,
        /// relationship searches and cross references do not until the image
        /// is opened. The roots keep their index either way. Read as a batch
        /// is dispatched, so a change reaches the batches dispatched after it.
        @Default(false)
        public var keepsDependencyIndexes: Bool

        /// One engine an always-index entry is limited to. `key` is what the
        /// entry matches an engine by — see `key(for:)`. `name` and
        /// `hostName` are what the engine was called when the user picked
        /// it, kept only to show the choice while that engine is not
        /// connected.
        ///
        /// Declared before `AlwaysIndexEntry` for the same MetaCodable reason
        /// `AlwaysIndexEntry` is declared before `Custom`.
        @Codable
        @MemberInit
        public struct EngineReference: Hashable, Sendable {
            @Default("")
            public var key: String

            @Default("")
            public var name: String

            @Default("")
            public var hostName: String
        }

        /// One row in the user-configured "always-index" list. `identifier`
        /// is either a full imagePath (leading `/`) matched verbatim against
        /// the engine's `imageList`, or an imageName matched against the
        /// last path component of any loaded image. Entries that don't
        /// resolve to a loaded image are silently skipped (no-op, not
        /// marked failed).
        ///
        /// `isEnabled` is the per-row on/off switch: a disabled entry is
        /// skipped at dispatch time but kept in the list, so the user can
        /// pause an image without deleting the row. Disabling follows the
        /// same semantics as removing the row — an already-running batch
        /// finishes naturally; only future dispatches are suppressed.
        ///
        /// `followDependencies` opts the entry into the BFS dependency
        /// expansion that main-executable batches use; when false (the
        /// default) the batch is constrained to the resolved image alone,
        /// so adding "SwiftUICore" indexes SwiftUICore literally rather
        /// than every framework it links against.
        ///
        /// `appliesToAllEngines` and `engines` decide which engines the row
        /// is dispatched on: every engine while the former is on, otherwise
        /// only those listed — none when the list is empty. The list is kept
        /// while the row applies to all engines, so switching back restores
        /// it. Taking an engine off a row is the same as switching the row
        /// off on that engine: a batch already running there finishes
        /// naturally. Rows persisted before the switch existed decode as
        /// applying to all engines, which is what they did.
        ///
        /// Declared before `Custom` so MetaCodable's `@Codable` macro can
        /// resolve the type when expanding `Custom`'s synthesized codable
        /// implementation; macro-generated code does not see types declared
        /// further down the same scope.
        @Codable
        @MemberInit
        public struct AlwaysIndexEntry: Equatable, Sendable {
            @Default(true)
            public var isEnabled: Bool

            @Default("")
            public var identifier: String

            @Default(false)
            public var followDependencies: Bool

            @Default(true)
            public var appliesToAllEngines: Bool

            /// Fully qualified for the same MetaCodable reason as
            /// `Custom.entries`.
            @Default([])
            public var engines: [Settings.Indexing.EngineReference]

            public static let `default` = Self()

            /// Whether the row is dispatched on the engine `engineKey`
            /// names, an `EngineReference.key(for:)` value. Says nothing
            /// about `isEnabled`, which callers check on their own.
            public func applies(toEngineWithKey engineKey: String) -> Bool {
                appliesToAllEngines || engines.contains { $0.key == engineKey }
            }

            /// Whether the engine `engineKey` names is one the row has been
            /// limited to. False for every engine while the row applies to
            /// all of them, since none is singled out.
            public func selectsEngine(withKey engineKey: String) -> Bool {
                !appliesToAllEngines && engines.contains { $0.key == engineKey }
            }

            /// Selects `engine` for the row or deselects it. Selecting one
            /// while the row applies to all engines limits the row to that
            /// engine alone. Deselecting the last one leaves the row on no
            /// engine rather than falling back to all of them, which would
            /// widen what deselecting was meant to narrow.
            public mutating func setEngine(_ engine: Settings.Indexing.EngineReference, isSelected: Bool) {
                if appliesToAllEngines {
                    guard isSelected else { return }
                    appliesToAllEngines = false
                    engines = [engine]
                } else if isSelected {
                    guard !engines.contains(where: { $0.key == engine.key }) else { return }
                    engines.append(engine)
                } else {
                    engines.removeAll { $0.key == engine.key }
                }
            }
        }

        /// Custom always-index list: user-maintained images that get indexed
        /// whenever a document opens, the engine changes, the entry list
        /// changes, or a fullReload fires.
        @Codable
        @MemberInit
        public struct Custom: Sendable {
            /// Whether the custom always-index list is honored.
            @Default(true)
            public var isEnabled: Bool

            /// Fully qualified path is required so MetaCodable's `@Codable`
            /// macro can resolve the type from its generated source file
            /// (the synthesized init lives in a separate compilation unit
            /// that does not have `Settings.Indexing` as an enclosing scope).
            @Default([])
            public var entries: [Settings.Indexing.AlwaysIndexEntry]

            public static let `default` = Self()
        }

        @Default(Custom.default)
        public var custom: Custom

        public static let `default` = Self()
    }
}
