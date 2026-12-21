import Foundation
import RuntimeViewerCrossReferences

/// A request the client sends to the CLI host.
///
/// Every engine-backed command carries its own ``SourceSelector``; the source
/// commands (`listSources`, `attach`, `detach`) address the host's set of
/// sources rather than one engine; the two host commands at the end are
/// answered by the host itself and never reach an engine.
public enum Command: Codable, Sendable, Hashable {
    case listImages(ListImagesCommand)
    case loadImage(LoadImageCommand)
    case listTypes(ListTypesCommand)
    case searchTypes(SearchTypesCommand)
    case interface(InterfaceCommand)
    case hierarchy(HierarchyCommand)
    case relationships(RelationshipsCommand)
    case memberAddresses(MemberAddressesCommand)
    case specialize(SpecializeCommand)
    case export(ExportCommand)
    case callers(CallersCommand)
    case callees(CalleesCommand)
    case typeReferences(TypeReferencesCommand)
    case symbolicate(SymbolicateCommand)
    case functions(FunctionsCommand)
    case disassemble(DisassembleCommand)
    case listSources(ListSourcesCommand)
    case attach(AttachCommand)
    case detach(DetachCommand)
    case hostStatus
    case shutdownHost(ShutdownReason)
}

extension Command {
    /// Whether the client may re-send the command to a freshly started host
    /// after the connection dropped mid-flight.
    ///
    /// Everything that only reads, or that re-running leaves in the same state
    /// (`load`), is retried once. Export writes files, attach injects into a
    /// process, detach may find its engine already gone on the replacement
    /// host, and a shutdown must not be repeated against the host that
    /// replaced the one it stopped.
    public var isRetryable: Bool {
        switch self {
        case .export, .attach, .detach, .shutdownHost:
            return false
        case .listImages, .loadImage, .listTypes, .searchTypes, .interface, .hierarchy,
             .relationships, .memberAddresses, .specialize, .listSources, .hostStatus,
             .callers, .callees, .typeReferences, .symbolicate, .functions, .disassemble:
            return true
        }
    }

    /// The source an engine-backed command targets; `nil` for host commands.
    public var source: SourceSelector? {
        switch self {
        case .listImages(let command): return command.source
        case .loadImage(let command): return command.source
        case .listTypes(let command): return command.source
        case .searchTypes(let command): return command.source
        case .interface(let command): return command.source
        case .hierarchy(let command): return command.source
        case .relationships(let command): return command.source
        case .memberAddresses(let command): return command.source
        case .specialize(let command): return command.source
        case .export(let command): return command.source
        case .callers(let command): return command.source
        case .callees(let command): return command.source
        case .typeReferences(let command): return command.source
        case .symbolicate(let command): return command.source
        case .functions(let command): return command.source
        case .disassemble(let command): return command.source
        case .detach(let command): return command.source
        case .listSources, .attach, .hostStatus, .shutdownHost: return nil
        }
    }

    /// A short name for logs and progress lines.
    public var name: String {
        switch self {
        case .listImages: return "images"
        case .loadImage: return "load"
        case .listTypes: return "types"
        case .searchTypes: return "search"
        case .interface: return "interface"
        case .hierarchy: return "hierarchy"
        case .relationships: return "relationships"
        case .memberAddresses: return "members"
        case .specialize: return "specialize"
        case .export: return "export"
        case .callers: return "callers"
        case .callees: return "callees"
        case .typeReferences: return "references"
        case .symbolicate: return "symbolicate"
        case .functions: return "functions"
        case .disassemble: return "disassemble"
        case .listSources: return "sources"
        case .attach: return "attach"
        case .detach: return "detach"
        case .hostStatus: return "host status"
        case .shutdownHost: return "host shutdown"
        }
    }
}

// MARK: - Shared option types

/// Which set of interface generation options a command uses.
public enum GenerationOptionsChoice: String, Codable, Sendable, Hashable, CaseIterable {
    /// The library defaults, which print a macro's expansion folded: an `@Observable` class reads as
    /// its source does.
    case `default`
    /// Every comment and layout detail switched on, and macro expansions printed as the binary holds
    /// them (`GenerationOptions.mcp`).
    case full
    /// What the RuntimeViewer app currently has configured, read from its
    /// persisted options and settings. Falls back to the defaults when the app
    /// has never written them.
    case application = "app"
}

/// A filter on the kind of runtime object, as accepted by `--kind`.
public enum TypeKindFilter: String, Codable, Sendable, Hashable, CaseIterable {
    case objcClass = "objc-class"
    case objcProtocol = "objc-protocol"
    case objcCategory = "objc-category"
    case swiftClass = "swift-class"
    case swiftStruct = "swift-struct"
    case swiftEnum = "swift-enum"
    case swiftProtocol = "swift-protocol"
    case swiftTypeAlias = "swift-typealias"
    case swiftExtension = "swift-extension"
    case swiftConformance = "swift-conformance"
    case cStruct = "c-struct"
    case cUnion = "c-union"
    case cPlusPlusClass = "cpp-class"
    case cPlusPlusClassTemplate = "cpp-class-template"
    case cPlusPlusNamespace = "cpp-namespace"

    /// Whether this filter targets a C++ runtime object kind.
    public var isCPlusPlus: Bool {
        switch self {
        case .cPlusPlusClass, .cPlusPlusClassTemplate, .cPlusPlusNamespace:
            return true
        default:
            return false
        }
    }
}

/// The images a callers or references query reads, as `--scope` spells it.
public enum CrossReferenceScopeChoice: String, Codable, Sendable, Hashable, CaseIterable {
    /// The image `--image` names, alone.
    case image
    /// Every image the engine has indexed.
    case indexed
}

/// How an export lays out one language's interfaces.
public enum ExportLayout: String, Codable, Sendable, Hashable, CaseIterable {
    /// One file per image: `<Image>.h` or `<Image>.swiftinterface`.
    case single
    /// One file per type under `ObjCHeaders/` or `SwiftInterfaces/`.
    case directory
}

/// Which process `attach` targets.
public enum AttachTarget: Codable, Sendable, Hashable {
    case processIdentifier(Int32)
    /// Matched case-insensitively against the process name and the executable's
    /// file name; several matches are an error that lists their identifiers.
    case processName(String)
}

/// Why a host was asked to shut down.
public enum ShutdownReason: String, Codable, Sendable, Hashable {
    /// `host stop` or `host restart`.
    case userRequest
    /// The RuntimeViewer app is starting and takes over as host.
    case applicationTakeover
}

// MARK: - Command payloads

public struct ListImagesCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// Only images the engine has loaded and indexed.
    public var loadedOnly: Bool
    /// Case-insensitive substring the image path must contain.
    public var query: String?

    public init(source: SourceSelector = .local, loadedOnly: Bool = false, query: String? = nil) {
        self.source = source
        self.loadedOnly = loadedOnly
        self.query = query
    }
}

public struct LoadImageCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// Absolute path of the image, or a kernelcache bundle identifier / short name.
    public var imagePath: String
    /// Whether to include C++ objects when indexing the image.
    public var includesCPlusPlusObjects: Bool

    public init(source: SourceSelector = .local, imagePath: String, includesCPlusPlusObjects: Bool = false) {
        self.source = source
        self.imagePath = imagePath
        self.includesCPlusPlusObjects = includesCPlusPlusObjects
    }
}

public struct ListTypesCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// An absolute path or a short image name; `nil` means every loaded image.
    public var image: String?
    /// Empty means every kind.
    public var kinds: [TypeKindFilter]
    /// Whether to include C++ objects when listing types.
    public var includesCPlusPlusObjects: Bool

    public init(source: SourceSelector = .local, image: String? = nil, kinds: [TypeKindFilter] = [], includesCPlusPlusObjects: Bool = false) {
        self.source = source
        self.image = image
        self.kinds = kinds
        self.includesCPlusPlusObjects = includesCPlusPlusObjects
    }
}

public struct SearchTypesCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String?
    public var query: String
    public var isRegularExpression: Bool
    public var kinds: [TypeKindFilter]
    /// Whether to include C++ objects when searching types.
    public var includesCPlusPlusObjects: Bool

    public init(source: SourceSelector = .local, image: String? = nil, query: String, isRegularExpression: Bool = false, kinds: [TypeKindFilter] = [], includesCPlusPlusObjects: Bool = false) {
        self.source = source
        self.image = image
        self.query = query
        self.isRegularExpression = isRegularExpression
        self.kinds = kinds
        self.includesCPlusPlusObjects = includesCPlusPlusObjects
    }
}

public struct InterfaceCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String?
    public var typeName: String
    public var options: GenerationOptionsChoice

    public init(source: SourceSelector = .local, image: String? = nil, typeName: String, options: GenerationOptionsChoice = .default) {
        self.source = source
        self.image = image
        self.typeName = typeName
        self.options = options
    }
}

public struct HierarchyCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String?
    public var typeName: String

    public init(source: SourceSelector = .local, image: String? = nil, typeName: String) {
        self.source = source
        self.image = image
        self.typeName = typeName
    }
}

public struct RelationshipsCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String?
    public var typeName: String

    public init(source: SourceSelector = .local, image: String? = nil, typeName: String) {
        self.source = source
        self.image = image
        self.typeName = typeName
    }
}

public struct MemberAddressesCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String?
    public var typeName: String
    /// Case-insensitive substring the member name must contain.
    public var memberName: String?

    public init(source: SourceSelector = .local, image: String? = nil, typeName: String, memberName: String? = nil) {
        self.source = source
        self.image = image
        self.typeName = typeName
        self.memberName = memberName
    }
}

public struct SpecializeCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String
    public var typeName: String
    /// Generic parameter name → candidate display name. Empty lists the parameters.
    public var arguments: [String: String]
    /// List the parameters and their candidates instead of specializing.
    public var listOnly: Bool
    public var options: GenerationOptionsChoice

    public init(source: SourceSelector = .local, image: String, typeName: String, arguments: [String: String] = [:], listOnly: Bool = false, options: GenerationOptionsChoice = .default) {
        self.source = source
        self.image = image
        self.typeName = typeName
        self.arguments = arguments
        self.listOnly = listOnly
        self.options = options
    }
}

public struct ExportCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    public var image: String
    /// Absolute path; the client resolves relative paths before sending.
    public var outputDirectory: String
    public var objcLayout: ExportLayout
    public var swiftLayout: ExportLayout
    /// Layout for C++ headers when exporting C++ objects; `nil` uses `.single`
    /// when C++ export is requested or when targeting `--source kernel`.
    public var cPlusPlusLayout: ExportLayout?
    public var includesCPlusPlusObjects: Bool
    public var includeMetadata: Bool
    public var options: GenerationOptionsChoice

    public init(
        source: SourceSelector = .local,
        image: String,
        outputDirectory: String,
        objcLayout: ExportLayout = .single,
        swiftLayout: ExportLayout = .single,
        cPlusPlusLayout: ExportLayout? = nil,
        includesCPlusPlusObjects: Bool = false,
        includeMetadata: Bool = true,
        options: GenerationOptionsChoice = .default
    ) {
        self.source = source
        self.image = image
        self.outputDirectory = outputDirectory
        self.objcLayout = objcLayout
        self.swiftLayout = swiftLayout
        self.cPlusPlusLayout = cPlusPlusLayout
        self.includesCPlusPlusObjects = includesCPlusPlusObjects
        self.includeMetadata = includeMetadata
        self.options = options
    }
}

public struct ListSourcesCommand: Codable, Sendable, Hashable {
    /// Seconds to keep re-reading the sources, so Bonjour peers that are still
    /// connecting can show up. `0` answers at once. The host answers earlier
    /// when the list has stopped changing for a few seconds.
    public var waitSeconds: TimeInterval

    public init(waitSeconds: TimeInterval = 0) {
        self.waitSeconds = waitSeconds
    }
}

public struct AttachCommand: Codable, Sendable, Hashable {
    public var target: AttachTarget

    public init(target: AttachTarget) {
        self.target = target
    }
}

public struct DetachCommand: Codable, Sendable, Hashable {
    /// The source to drop; must name an attached process or a Bonjour peer.
    public var source: SourceSelector

    public init(source: SourceSelector) {
        self.source = source
    }
}

public struct CallersCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// `-[Class selector]`, a Swift member as `members` prints it, a symbol,
    /// or `0x…` with ``image``; a selector when ``isSelector``.
    public var target: String
    public var isSelector: Bool
    /// The image the target is in: an address needs it, and it picks one
    /// of several definitions of a symbol. With the `image` scope, the image
    /// scanned too.
    public var image: String?
    public var scope: CrossReferenceScopeChoice
    /// Keep only sends whose receiver is this class or is unknown.
    public var receiverClassName: String?
    public var limit: Int?

    public init(source: SourceSelector = .local, target: String, isSelector: Bool = false, image: String? = nil, scope: CrossReferenceScopeChoice = .indexed, receiverClassName: String? = nil, limit: Int? = nil) {
        self.source = source
        self.target = target
        self.isSelector = isSelector
        self.image = image
        self.scope = scope
        self.receiverClassName = receiverClassName
        self.limit = limit
    }
}

public struct CalleesCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// Spelled as for ``CallersCommand/target``; a selector has no callees.
    public var target: String
    public var image: String?
    /// Keep retains, releases and other runtime helper calls.
    public var includesRuntimeHelperCalls: Bool
    public var limit: Int?

    public init(source: SourceSelector = .local, target: String, image: String? = nil, includesRuntimeHelperCalls: Bool = false, limit: Int? = nil) {
        self.source = source
        self.target = target
        self.image = image
        self.includesRuntimeHelperCalls = includesRuntimeHelperCalls
        self.limit = limit
    }
}

public struct TypeReferencesCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// An Objective-C class, or a Swift struct, enum or class.
    public var typeName: String
    public var image: String?
    public var scope: CrossReferenceScopeChoice
    public var limit: Int?

    public init(source: SourceSelector = .local, typeName: String, image: String? = nil, scope: CrossReferenceScopeChoice = .indexed, limit: Int? = nil) {
        self.source = source
        self.typeName = typeName
        self.image = image
        self.scope = scope
        self.limit = limit
    }
}

public struct SymbolicateCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// Unslid.
    public var addresses: [UInt64]
    /// The image whose addresses these are; without it each is read in the
    /// first image that maps it, the shared cache first.
    public var image: String?

    public init(source: SourceSelector = .local, addresses: [UInt64], image: String? = nil) {
        self.source = source
        self.addresses = addresses
        self.image = image
    }
}

public struct FunctionsCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// The image listed: an absolute path or a short name.
    public var image: String
    /// List only the functions nothing names, each with who calls it and
    /// where its address is taken.
    public var listsOnlyUnnamedFunctions: Bool
    /// Keep only the named functions whose printed name contains this,
    /// case-sensitively.
    public var displayNameSubstring: String?
    public var limit: Int?

    public init(source: SourceSelector = .local, image: String, listsOnlyUnnamedFunctions: Bool = false, displayNameSubstring: String? = nil, limit: Int? = nil) {
        self.source = source
        self.image = image
        self.listsOnlyUnnamedFunctions = listsOnlyUnnamedFunctions
        self.displayNameSubstring = displayNameSubstring
        self.limit = limit
    }
}

public struct DisassembleCommand: Codable, Sendable, Hashable {
    public var source: SourceSelector
    /// The image the function is in: an absolute path or a short name.
    public var image: String
    /// The function holding an unslid address, or the one a name names.
    public var function: RuntimeFunctionSelector
    /// How the text is laid out: in aligned columns, or in the compact
    /// layout `--compact` asks for. New in protocol version 5.
    public var textStyle: RuntimeDisassemblyTextStyle

    public init(source: SourceSelector = .local, image: String, function: RuntimeFunctionSelector, textStyle: RuntimeDisassemblyTextStyle = .aligned) {
        self.source = source
        self.image = image
        self.function = function
        self.textStyle = textStyle
    }
}
