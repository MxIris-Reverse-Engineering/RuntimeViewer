import ArgumentParser
import Foundation
import RuntimeViewerCore
import RuntimeViewerCrossReferences

extension RuntimeViewerCommandLineTool {
    public struct Images: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "List the images the host can inspect.")

        @OptionGroup public var globalOptions: GlobalOptions

        @Flag(name: .long, help: "Only images that are loaded and indexed.")
        public var loaded = false

        @Option(name: .long, help: ArgumentHelp("Case-insensitive substring the path must contain.", valueName: "text"))
        public var query: String?

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .listImages(ListImagesCommand(source: globalOptions.source, loadedOnly: loaded, query: query))
            )
        }
    }

    public struct Load: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "Load an image into the host and index it.")

        @OptionGroup public var globalOptions: GlobalOptions

        private static var imagePathHelp: ArgumentHelp {
            if RuntimeKernelCache.isAvailable {
                return ArgumentHelp("Path of the Mach-O image, framework binary, dylib, or kernel image identifier.")
            }
            return ArgumentHelp("Path of the Mach-O image, framework binary, or dylib.")
        }

        @Argument(help: imagePathHelp)
        public var imagePath: String

        @Flag(name: .customLong("include-cpp"), help: "Also index C++ types in the image.")
        public var includeCpp = false

        public init() {}

        public func run() async throws {
            let resolvedPath = resolvedImagePath()
            try await CommandRunner(globalOptions: globalOptions).run(
                .loadImage(LoadImageCommand(source: globalOptions.source, imagePath: resolvedPath, includesCPlusPlusObjects: includeCpp))
            )
        }

        func resolvedImagePath(isRegularFile: (String) -> Bool = isRegularFile(atPath:)) -> String {
            imageArgument(imagePath, isRegularFile: isRegularFile)
        }
    }

    public struct Types: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "List the types of an image.")

        @OptionGroup public var globalOptions: GlobalOptions

        @Option(name: .long, help: ArgumentHelp("Image path or short name. Defaults to every loaded image.", valueName: "image"))
        public var image: String?

        @Option(name: .long, help: ArgumentHelp("Only these kinds; repeatable.", valueName: "kind"))
        public var kind: [TypeKindFilter] = []

        @Flag(name: .customLong("include-cpp"), help: "Include C++ classes, templates and namespaces.")
        public var includeCpp = false

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .listTypes(ListTypesCommand(source: globalOptions.source, image: image.map(imageArgument), kinds: kind, includesCPlusPlusObjects: includeCpp))
            )
        }
    }

    public struct Search: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "Find types whose name contains text or matches a regular expression.")

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Substring (case-insensitive) or, with --regex, a regular expression.")
        public var query: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name. Defaults to every loaded image.", valueName: "image"))
        public var image: String?

        @Flag(name: .long, help: "Treat the query as a regular expression.")
        public var regex = false

        @Option(name: .long, help: ArgumentHelp("Only these kinds; repeatable.", valueName: "kind"))
        public var kind: [TypeKindFilter] = []

        @Flag(name: .customLong("include-cpp"), help: "Include C++ classes, templates and namespaces.")
        public var includeCpp = false

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .searchTypes(SearchTypesCommand(source: globalOptions.source, image: image.map(imageArgument), query: query, isRegularExpression: regex, kinds: kind, includesCPlusPlusObjects: includeCpp))
            )
        }
    }

    public struct Interface: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "Print the interface of a type.")

        @OptionGroup public var globalOptions: GlobalOptions
        @OptionGroup public var generation: GenerationOptionsArguments

        @Argument(help: "Type name or display name.")
        public var typeName: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name. Defaults to every loaded image.", valueName: "image"))
        public var image: String?

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .interface(InterfaceCommand(source: globalOptions.source, image: image.map(imageArgument), typeName: typeName, options: generation.choice))
            )
        }
    }

    public struct Hierarchy: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "Print the class hierarchy of a type.")

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Type name or display name.")
        public var typeName: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name.", valueName: "image"))
        public var image: String?

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .hierarchy(HierarchyCommand(source: globalOptions.source, image: image.map(imageArgument), typeName: typeName))
            )
        }
    }

    public struct Relationships: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "List the subclasses and conforming types of a type across the loaded images.")

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Type name or display name.")
        public var typeName: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name.", valueName: "image"))
        public var image: String?

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .relationships(RelationshipsCommand(source: globalOptions.source, image: image.map(imageArgument), typeName: typeName))
            )
        }
    }

    public struct Members: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "List the runtime addresses of a type's members.")

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Type name or display name.")
        public var typeName: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name.", valueName: "image"))
        public var image: String?

        @Option(name: .long, help: ArgumentHelp("Only members whose name contains this text.", valueName: "text"))
        public var member: String?

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .memberAddresses(MemberAddressesCommand(source: globalOptions.source, image: image.map(imageArgument), typeName: typeName, memberName: member))
            )
        }
    }

    public struct Callers: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "List the code that calls a function or method, or sends a selector, across the indexed images.",
            discussion: """
                The target is -[Class selector] or +[Class selector], a Swift member as `members` prints it, \
                a symbol (_objc_msgSend, CFRelease, a mangled Swift name), or 0x… with --image; with \
                --selector, a selector. Only images the engine has indexed are scanned: `load` the others \
                first. Addresses are unslid.
                """,
            shouldDisplay: RuntimeCrossReferences.isAvailable
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "The function, method, member, symbol, address or selector.")
        public var target: String

        @Flag(name: .long, help: "The target is a selector: list every send of it.")
        public var selector = false

        @Option(name: .long, help: ArgumentHelp("Image path or short name the target is in; an address needs it.", valueName: "image"))
        public var image: String?

        @Option(name: .long, help: ArgumentHelp("Scan the image --image names, or every indexed image.", valueName: "image|indexed"))
        public var scope: CrossReferenceScopeChoice = .indexed

        @Option(name: .long, help: ArgumentHelp("Keep only sends whose receiver is this class or is unknown.", valueName: "class"))
        public var receiver: String?

        @Option(name: .long, help: ArgumentHelp("Report at most this many references.", valueName: "count"))
        public var limit: Int?

        public init() {}

        public func validate() throws {
            if let limit, limit < 1 { throw ValidationError("--limit takes a positive number.") }
            if scope == .image, image == nil { throw ValidationError("--scope image scans the image --image names; name one.") }
        }

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .callers(CallersCommand(source: globalOptions.source, target: target, isSelector: selector, image: image.map(imageArgument), scope: scope, receiverClassName: receiver, limit: limit))
            )
        }
    }

    public struct Callees: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "List what a function or method references, in instruction order.",
            discussion: "The target is spelled as for `callers`, without --selector: a selector has no code of its own.",
            shouldDisplay: RuntimeCrossReferences.isAvailable
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "The function, method, member, symbol or address.")
        public var target: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name the target is in; an address needs it.", valueName: "image"))
        public var image: String?

        @Flag(name: .long, help: "Keep retains, releases and other runtime helper calls.")
        public var includeRuntime = false

        @Option(name: .long, help: ArgumentHelp("Report at most this many references.", valueName: "count"))
        public var limit: Int?

        public init() {}

        public func validate() throws {
            if let limit, limit < 1 { throw ValidationError("--limit takes a positive number.") }
        }

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .callees(CalleesCommand(source: globalOptions.source, target: target, image: image.map(imageArgument), includesRuntimeHelperCalls: includeRuntime, limit: limit))
            )
        }
    }

    public struct References: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "List the code that references a type — an Objective-C class, or a Swift struct, enum or class — across the indexed images.",
            shouldDisplay: RuntimeCrossReferences.isAvailable
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Type name or display name.")
        public var typeName: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name that defines the type.", valueName: "image"))
        public var image: String?

        @Option(name: .long, help: ArgumentHelp("Scan the image --image names, or every indexed image.", valueName: "image|indexed"))
        public var scope: CrossReferenceScopeChoice = .indexed

        @Option(name: .long, help: ArgumentHelp("Report at most this many references.", valueName: "count"))
        public var limit: Int?

        public init() {}

        public func validate() throws {
            if let limit, limit < 1 { throw ValidationError("--limit takes a positive number.") }
            if scope == .image, image == nil { throw ValidationError("--scope image scans the image --image names; name one.") }
        }

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .typeReferences(TypeReferencesCommand(source: globalOptions.source, typeName: typeName, image: image.map(imageArgument), scope: scope, limit: limit))
            )
        }
    }

    public struct Symbolicate: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Say what each unslid address is: inside which function, a stub and where it leads, a pointer slot and what it holds, a string, or the nearest symbol.",
            shouldDisplay: RuntimeCrossReferences.isAvailable
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Unslid addresses, 0x… or decimal.")
        public var addresses: [String]

        @Option(name: .long, help: ArgumentHelp("Image path or short name the addresses are in; without it each is read in the first image that maps it.", valueName: "image"))
        public var image: String?

        public init() {}

        public func validate() throws {
            guard !addresses.isEmpty else { throw ValidationError("Name at least one address.") }
            _ = try addresses.map(Self.parseAddress)
        }

        static func parseAddress(_ text: String) throws -> UInt64 {
            let value = text.lowercased().hasPrefix("0x") ? UInt64(text.dropFirst(2), radix: 16) : UInt64(text)
            guard let value else { throw ValidationError("'\(text)' is no address: write it in hexadecimal with 0x, or in decimal.") }
            return value
        }

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .symbolicate(SymbolicateCommand(source: globalOptions.source, addresses: try addresses.map(Self.parseAddress), image: image.map(imageArgument)))
            )
        }
    }

    public struct Functions: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "List an image's functions in address order: start, size, where the name came from, and the name — or, for a function nothing names, who calls it and where its address is taken.",
            discussion: """
                Name sources: symbol (the symbol table or the export trie), objc (an Objective-C method \
                list), swift (Swift metadata), - (nothing). Swift names are printed demangled with their \
                module, C symbols with their underscore. \
                Finding who calls a function nothing names scans the whole image's code. Addresses are unslid.
                """,
            shouldDisplay: RuntimeCrossReferences.isAvailable
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Option(name: .long, help: ArgumentHelp("Image path or short name to list.", valueName: "image"))
        public var image: String

        @Flag(name: .long, help: "List only the functions nothing names.")
        public var unnamedOnly = false

        @Option(name: .long, help: ArgumentHelp("Keep only the named functions whose printed name contains this text, case-sensitively.", valueName: "text"))
        public var matching: String?

        @Option(name: .long, help: ArgumentHelp("List at most this many functions.", valueName: "count"))
        public var limit: Int?

        public init() {}

        public func validate() throws {
            if let limit, limit < 1 { throw ValidationError("--limit takes a positive number.") }
        }

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .functions(FunctionsCommand(source: globalOptions.source, image: imageArgument(image), listsOnlyUnnamedFunctions: unnamedOnly, displayNameSubstring: matching, limit: limit))
            )
        }
    }

    public struct Disassemble: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Print a function's annotated disassembly: Capstone's operands, addresses included, and a comment at the end of each line naming what a call or a branch reaches and every other address an instruction makes.",
            discussion: """
                Pick the function with --address, any unslid address in it, or with --name, its name as \
                the image spells it (-[NSOperation start], _CFRelease, a mangled Swift name) or demangled — \
                the whole name, not part of it. A function nothing names is headed with who calls it, which \
                scans the whole image's code.
                """,
            shouldDisplay: RuntimeCrossReferences.isAvailable
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Option(name: .long, help: ArgumentHelp("Image path or short name the function is in.", valueName: "image"))
        public var image: String

        @Option(name: .long, help: ArgumentHelp("An unslid address in the function, 0x… or decimal.", valueName: "address"))
        public var address: String?

        // A name may start with `-`: `-[NSOperation start]`.
        @Option(name: .long, parsing: .unconditional, help: ArgumentHelp("The function's name, as its image spells it or demangled.", valueName: "name"))
        public var name: String?

        @Flag(name: .long, help: "Print the compact text: each line starts with the instruction's offset into the function (+0x1c) and no column is padded; a branch inside the function goes to its offset, and a message send's comment names the method alone. Every other name the aligned text prints stays.")
        public var compact = false

        public init() {}

        public func validate() throws {
            switch (address, name) {
            case (nil, nil):
                throw ValidationError("Pick the function with --address or --name.")
            case (_?, _?):
                throw ValidationError("Pick the function with --address or --name, not both.")
            case (let address?, nil):
                _ = try Symbolicate.parseAddress(address)
            case (nil, _?):
                break
            }
        }

        var selection: RuntimeFunctionSelector {
            get throws {
                if let address { return .address(try Symbolicate.parseAddress(address)) }
                return .name(name ?? "")
            }
        }

        var command: DisassembleCommand {
            get throws {
                DisassembleCommand(source: globalOptions.source, image: imageArgument(image), function: try selection, textStyle: compact ? .compact : .aligned)
            }
        }

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(.disassemble(try command))
        }
    }

    public struct Specialize: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Specialize a generic Swift type and print the resulting interface.",
            discussion: "Run with --list first to see the generic parameters and their candidates, then pass one --argument per parameter."
        )

        @OptionGroup public var globalOptions: GlobalOptions
        @OptionGroup public var generation: GenerationOptionsArguments

        @Argument(help: "Generic type name or display name.")
        public var typeName: String

        @Option(name: .long, help: ArgumentHelp("Image path or short name that defines the type.", valueName: "image"))
        public var image: String

        @Flag(name: .long, help: "List the generic parameters and candidates instead of specializing.")
        public var list = false

        @Option(name: .long, help: ArgumentHelp("Bind a generic parameter to a candidate; repeatable.", valueName: "Parameter=Type"))
        public var argument: [String] = []

        public init() {}

        public func validate() throws {
            for binding in argument where binding.split(separator: "=", maxSplits: 1).count != 2 {
                throw ValidationError("'\(binding)' is not of the form Parameter=Type.")
            }
        }

        public func run() async throws {
            var arguments: [String: String] = [:]
            for binding in argument {
                let parts = binding.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                arguments[parts[0]] = parts[1]
            }
            try await CommandRunner(globalOptions: globalOptions).run(
                .specialize(SpecializeCommand(source: globalOptions.source, image: imageArgument(image), typeName: typeName, arguments: arguments, listOnly: list, options: generation.choice))
            )
        }
    }

    public struct Export: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(abstract: "Export every interface of an image to a directory.")

        @OptionGroup public var globalOptions: GlobalOptions
        @OptionGroup public var generation: GenerationOptionsArguments

        @Argument(help: "Image path or short name.")
        public var image: String

        @Option(name: .long, help: ArgumentHelp("Directory to write into; created if missing.", valueName: "directory"))
        public var output: String

        @Option(name: .long, help: ArgumentHelp("Layout of the Objective-C headers.", valueName: "layout"))
        public var objc: ExportLayout = .single

        @Option(name: .long, help: ArgumentHelp("Layout of the Swift interfaces.", valueName: "layout"))
        public var swift: ExportLayout = .single

        @Option(name: .long, help: ArgumentHelp("Layout of the C++ headers; implies including C++ types.", valueName: "layout"))
        public var cpp: ExportLayout?

        @Flag(name: .customLong("no-metadata"), help: "Do not write the metadata file next to the interfaces.")
        public var noMetadata = false

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .export(ExportCommand(
                    source: globalOptions.source,
                    image: imageArgument(image),
                    outputDirectory: GlobalOptions.absolutePath(output),
                    objcLayout: objc,
                    swiftLayout: swift,
                    cPlusPlusLayout: cpp,
                    includesCPlusPlusObjects: cpp != nil,
                    includeMetadata: !noMetadata,
                    options: generation.choice
                ))
            )
        }
    }
}

extension RuntimeViewerCommandLineTool {
    public struct Sources: AsyncParsableCommand {
        private static var sourcesDiscussion: String {
            sourcesDiscussion(
                isKernelCacheAvailable: RuntimeKernelCache.isAvailable,
                isExclaveKitAvailable: RuntimeExclaveKit.isAvailable
            )
        }

        static func sourcesDiscussion(
            isKernelCacheAvailable: Bool,
            isExclaveKitAvailable: Bool
        ) -> String {
            var localSources = ["local", "catalyst", "driverkit"]
            if isKernelCacheAvailable {
                localSources.append("kernel")
            }
            if isExclaveKitAvailable {
                localSources.append("exclavekit")
            }
            localSources.append("attached processes")
            return "Sources are grouped by host: this Mac (\(localSources.joined(separator: ", "))), then each device or peer found over Bonjour. Peers take a few seconds to connect after the host starts; --wait keeps looking."
        }

        public static let configuration = CommandConfiguration(
            abstract: "List the runtime sources the host can serve and the selector that reaches each.",
            discussion: sourcesDiscussion
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Option(name: .long, help: ArgumentHelp("Keep re-reading the sources for this many seconds so peers still connecting can appear; answers earlier once the list has settled.", valueName: "seconds"))
        public var wait: Double = 0

        public init() {}

        public func run() async throws {
            try await CommandRunner(globalOptions: globalOptions).run(
                .listSources(ListSourcesCommand(waitSeconds: max(0, wait)))
            )
        }
    }

    public struct Attach: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Inject into a running process and make its runtime a source.",
            discussion: "Needs the helper daemon (RuntimeViewer → Settings → Helper Service) and a RuntimeViewer.app to take the payload from (installed, or named with `host run --app-bundle` / $\(ApplicationBundleLocator.environmentVariable)). Prints the selector to pass to --source afterwards: pid:<n> for a Mac process, engine:<id> for a simulator process."
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "Process identifier, or a process name (matched against the process name and the executable's file name, case-insensitively).")
        public var target: String

        public init() {}

        public func run() async throws {
            let attachTarget: AttachTarget
            if let processIdentifier = Int32(target) {
                attachTarget = .processIdentifier(processIdentifier)
            } else {
                attachTarget = .processName(target)
            }
            try await CommandRunner(globalOptions: globalOptions).run(.attach(AttachCommand(target: attachTarget)))
        }
    }

    public struct Detach: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Drop an attached process or a Bonjour peer.",
            discussion: "A detached Mac process stays injected but is no longer a source and is not reconnected on the next start. A Bonjour peer is disconnected and may be rediscovered."
        )

        @OptionGroup public var globalOptions: GlobalOptions

        @Argument(help: "What to detach: a pid, pid:<n>, process:<name> or engine:<identifier>. Defaults to --source.")
        public var target: String?

        public init() {}

        public func validate() throws {
            if let target {
                guard Self.selector(from: target) != nil else {
                    throw ValidationError("'\(target)' is not a pid or a source selector (pid:<n>, process:<name>, engine:<identifier>).")
                }
            } else if globalOptions.source == .local {
                throw ValidationError("Pass what to detach: a pid, process:<name> or engine:<identifier>.")
            }
        }

        public func run() async throws {
            let selector = target.flatMap(Self.selector(from:)) ?? globalOptions.source
            try await CommandRunner(globalOptions: globalOptions).run(.detach(DetachCommand(source: selector)))
        }

        static func selector(from target: String) -> SourceSelector? {
            if let processIdentifier = Int32(target) {
                return .attachedProcess(processIdentifier: processIdentifier)
            }
            return SourceSelector(target)
        }
    }
}

/// `--options` and its `--full` shorthand.
public struct GenerationOptionsArguments: ParsableArguments, Sendable {
    @Option(name: .long, help: ArgumentHelp("Interface generation options: default, full, or app (what the RuntimeViewer app has configured).", valueName: "choice"))
    public var options: GenerationOptionsChoice = .default

    @Flag(name: .long, help: "Shorthand for --options full.")
    public var full = false

    public init() {}

    public var choice: GenerationOptionsChoice {
        full ? .full : options
    }
}

/// An `--image` value: paths become absolute, short names pass through.
///
/// Kept as a one-argument function so it can be handed to `ArgumentParser` as a
/// `transform`; the seam below is what the tests drive.
func imageArgument(_ value: String) -> String {
    imageArgument(value, isRegularFile: isRegularFile(atPath:))
}

/// True for a regular file, false for a directory or nothing at all.
func isRegularFile(atPath path: String) -> Bool {
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
}

func imageArgument(_ value: String, isRegularFile: (String) -> Bool) -> String {
    if value.hasPrefix("/") || value.hasPrefix("~") || value.hasPrefix(".") || value.contains("/") {
        return GlobalOptions.absolutePath(value)
    }
    // A bare name that is a file here is a relative path, and only this process
    // knows what it is relative to: the host's working directory is whatever
    // the client that happened to start it had, so the same command would read
    // a different file — or none — depending on who started the host.
    //
    // Directories are excluded on purpose: a project holding a `Foundation/`
    // or `AppKit/` directory is ordinary, and treating it as the image would
    // shadow the framework of that name.
    if isRegularFile(value) {
        return GlobalOptions.absolutePath(value)
    }
    return value
}
