import Foundation
import RuntimeViewerCrossReferences

/// What a renderer produces: the document for standard output, plus notes
/// that belong on standard error so they never mix with the result.
public struct RenderedOutput: Equatable, Sendable {
    public var output: String
    public var notes: [String]

    public init(output: String, notes: [String] = []) {
        self.output = output
        self.notes = notes
    }
}

/// Human-readable rendering of results and failures.
public enum TextRenderer {
    public static func render(_ result: CommandResult) -> RenderedOutput {
        switch result {
        case .imageList(let result):
            return render(result)
        case .imageLoaded(let result):
            let state = result.wasAlreadyLoaded ? "Indexed" : "Loaded and indexed"
            return RenderedOutput(output: "\(state) \(result.imagePath): \(result.objectCount) type\(result.objectCount == 1 ? "" : "s")\n")
        case .typeList(let result):
            return render(result)
        case .interface(let result):
            return RenderedOutput(output: terminated(result.interfaceText))
        case .hierarchy(let result):
            return render(result)
        case .relationships(let result):
            return render(result)
        case .memberAddresses(let result):
            return render(result)
        case .specializationParameters(let result):
            return render(result)
        case .specialized(let result):
            return RenderedOutput(output: terminated(result.interfaceText), notes: result.warnings.map { "warning: \($0)" })
        case .export(let result):
            return render(result)
        case .crossReferences(let result):
            return render(result)
        case .symbolications(let result):
            return render(result)
        case .functionList(let result):
            return render(result)
        case .disassembly(let result):
            return RenderedOutput(output: terminated(result.text))
        case .sources(let result):
            return render(result)
        case .attached(let result):
            if result.wasAlreadyAttached {
                return RenderedOutput(output: "\(result.processName) (\(result.processIdentifier)) is already attached; use --source \(result.selector).\n")
            }
            return RenderedOutput(output: "Attached to \(result.processName) (\(result.processIdentifier)) over \(result.transport); use --source \(result.selector).\n")
        case .detached(let result):
            return RenderedOutput(output: "Detached \(result.displayName) (\(result.selector)).\n")
        case .hostStatus(let result):
            return render(result)
        case .shutdownAcknowledged(let result):
            return RenderedOutput(output: "CLI host \(result.processIdentifier) is shutting down (\(result.reason.rawValue)).\n")
        }
    }

    public static func render(_ failure: CommandFailure) -> String {
        "error: \(failure.message) [\(failure.code.rawValue)]\n"
    }

    // MARK: - Per result

    private static func render(_ result: ImageListResult) -> RenderedOutput {
        guard !result.images.isEmpty else {
            return RenderedOutput(output: "No images.\n")
        }
        let table = TextTable(
            header: ["LOADED", "NAME", "PATH"],
            rows: result.images.map { [$0.isLoaded ? "*" : "", $0.name, $0.path] }
        )
        return RenderedOutput(output: table.render())
    }

    private static func render(_ result: TypeListResult) -> RenderedOutput {
        guard !result.types.isEmpty else {
            return RenderedOutput(output: "No types matched in \(scopeDescription(result.imagePaths)).\n")
        }
        let table = TextTable(
            header: ["KIND", "NAME", "IMAGE"],
            rows: result.types.map { [$0.kind, $0.displayName, $0.imageName] }
        )
        return RenderedOutput(output: table.render())
    }

    private static func render(_ result: HierarchyResult) -> RenderedOutput {
        guard !result.hierarchy.isEmpty else {
            return RenderedOutput(output: "\(result.typeInfo.displayName) has no class hierarchy.\n")
        }
        var lines: [String] = []
        for (depth, name) in result.hierarchy.enumerated() {
            lines.append(String(repeating: "  ", count: depth) + name)
        }
        return RenderedOutput(output: lines.joined(separator: "\n") + "\n")
    }

    private static func render(_ result: RelationshipsResult) -> RenderedOutput {
        var lines: [String] = []
        lines.append("Subclasses (\(result.subclasses.count)):")
        lines.append(contentsOf: result.subclasses.map { "  \($0.displayName) (\($0.imageName))" })
        lines.append("Conforming types (\(result.conformingTypes.count)):")
        lines.append(contentsOf: result.conformingTypes.map { "  \($0.displayName) (\($0.imageName))" })
        return RenderedOutput(output: lines.joined(separator: "\n") + "\n")
    }

    private static func render(_ result: MemberAddressesResult) -> RenderedOutput {
        guard !result.members.isEmpty else {
            return RenderedOutput(output: "No member addresses for \(result.typeInfo.displayName).\n")
        }
        let table = TextTable(
            header: ["ADDRESS", "KIND", "NAME", "SYMBOL"],
            rows: result.members.map { [$0.address, $0.kind, $0.name, $0.symbolName] }
        )
        return RenderedOutput(output: table.render())
    }

    private static func render(_ result: CrossReferencesResult) -> RenderedOutput {
        let count = "\(result.references.count) reference\(result.references.count == 1 ? "" : "s") for \(result.subject)"
        let notes = [result.isComplete ? count : "\(count) — incomplete: the limit was reached or the query was stopped"]
        guard !result.references.isEmpty else {
            return RenderedOutput(output: "No references for \(result.subject).\n", notes: result.isComplete ? [] : notes)
        }
        let table = TextTable(
            header: ["SITE", "IMAGE", "FUNCTION", "KIND", "TARGET", "PRECISION"],
            rows: result.references.map { reference in
                [
                    reference.instructionAddress,
                    reference.imageName,
                    functionText(of: reference),
                    reference.kind + (reference.isRuntimeHelperCall ? " (runtime)" : ""),
                    reference.target,
                    reference.precision,
                ]
            }
        )
        return RenderedOutput(output: table.render(), notes: notes)
    }

    /// The referencing function's name, or its address, and how far into it
    /// the instruction lies.
    private static func functionText(of reference: RuntimeCrossReferenceRow) -> String {
        let base = reference.functionName ?? reference.functionSymbol ?? reference.functionAddress
        guard let functionAddress = UInt64(reference.functionAddress.dropFirst(2), radix: 16),
              let instructionAddress = UInt64(reference.instructionAddress.dropFirst(2), radix: 16),
              instructionAddress > functionAddress
        else { return base }
        return base + "+0x" + String(instructionAddress - functionAddress, radix: 16)
    }

    private static func render(_ result: SymbolicationsResult) -> RenderedOutput {
        let table = TextTable(
            header: ["ADDRESS", "IMAGE", "SECTION", "WHAT"],
            rows: result.symbolications.map { symbolication in
                [
                    symbolication.address,
                    symbolication.imageName ?? "-",
                    symbolication.segmentName.map { $0 + (symbolication.sectionName.map { "," + $0 } ?? "") } ?? "-",
                    symbolication.summary,
                ]
            }
        )
        return RenderedOutput(output: table.render())
    }

    /// One line a function, in columns: the address, the size
    /// right-aligned, where the name came from, and the name — or, for a
    /// function nothing names, its context in parentheses.
    private static func render(_ result: FunctionListResult) -> RenderedOutput {
        let imageName = ImageResolver.baseName(of: result.imagePath)
        let count = "\(result.matchedCount) function\(result.matchedCount == 1 ? "" : "s") in \(imageName)"
        let notes = [result.isComplete ? count : "\(count), the first \(result.functions.count) reported"]
        guard !result.functions.isEmpty else {
            return RenderedOutput(output: "No functions matched in \(imageName).\n", notes: notes)
        }
        let addressWidth = result.functions.map(\.address.count).max() ?? 0
        let sizeWidth = max(5, result.functions.map { String($0.size).count }.max() ?? 0)
        let lines = result.functions.map { function in
            let size = String(function.size)
            return [
                function.address + String(repeating: " ", count: addressWidth - function.address.count),
                String(repeating: " ", count: sizeWidth - size.count) + size,
                (function.nameSource ?? "-").padding(toLength: 7, withPad: " ", startingAt: 0),
                function.displayName ?? "(" + (function.context?.summary ?? "") + ")",
            ].joined(separator: "  ")
        }
        return RenderedOutput(output: lines.joined(separator: "\n") + "\n", notes: notes)
    }

    private static func render(_ result: SpecializationParametersResult) -> RenderedOutput {
        var lines = ["Generic parameters of \(result.typeInfo.displayName):"]
        for parameter in result.parameters {
            lines.append("  \(parameter.name): \(parameter.displayDescription)")
            if parameter.candidates.isEmpty {
                lines.append("    (no candidates)")
            }
            for candidate in parameter.candidates {
                let generic = candidate.isGeneric ? ", generic" : ""
                lines.append("    - \(candidate.displayName) (\(candidate.kind), \(candidate.imageName)\(generic))")
            }
        }
        return RenderedOutput(output: lines.joined(separator: "\n") + "\n")
    }

    private static func render(_ result: ExportResult) -> RenderedOutput {
        let duration = String(format: "%.1f", result.totalDuration)
        let cPlusPlus = result.cPlusPlusCount == 0 ? "" : ", C++ \(result.cPlusPlusCount)"
        let failed = result.failed == 0 ? "" : ", \(result.failed) failed"
        return RenderedOutput(output: "Exported \(result.succeeded) interface\(result.succeeded == 1 ? "" : "s") of \(result.imageName) to \(result.outputDirectory) in \(duration) s (Objective-C \(result.objcCount), Swift \(result.swiftCount)\(cPlusPlus)\(failed)).\n")
    }

    /// One block per host: its name and identifier, then a table of its sources.
    private static func render(_ result: SourcesResult) -> RenderedOutput {
        guard !result.hosts.isEmpty else {
            return RenderedOutput(output: "No sources.\n")
        }
        var blocks: [String] = []
        for host in result.hosts {
            var block = "\(host.hostName) [\(host.hostIdentifier)]\n"
            if host.sources.isEmpty {
                block += "  (no sources)\n"
            } else {
                let table = TextTable(
                    header: ["SELECTOR", "KIND", "NAME", "CONNECTED"],
                    rows: host.sources.map { [$0.selector.description, $0.kind.rawValue, $0.displayName, $0.isConnected ? "yes" : "no"] }
                )
                block += table.render().split(separator: "\n", omittingEmptySubsequences: false).dropLast().map { "  \($0)" }.joined(separator: "\n") + "\n"
            }
            blocks.append(block)
        }
        return RenderedOutput(output: blocks.joined(separator: "\n"))
    }

    private static func render(_ result: HostStatusResult) -> RenderedOutput {
        let formatter = ISO8601DateFormatter()
        var lines = [
            "Kind:               \(result.kind.rawValue)",
            "Process:            \(result.processIdentifier)",
            "Version:            \(result.version) (protocol \(result.protocolVersion))",
            "Started:            \(formatter.string(from: result.startedAt))",
            "Connections:        \(result.activeConnections)",
            "Commands in flight: \(result.inFlightCommands)",
            "Idle timeout:       \(result.idleTimeout.map { "\(Int($0)) s" } ?? "never")",
            "Shutting down:      \(result.isShuttingDown ? "yes" : "no")",
            "Loaded images:      \(result.loadedImagePaths.count)",
        ]
        lines.append(contentsOf: result.loadedImagePaths.map { "  \($0)" })
        return RenderedOutput(output: lines.joined(separator: "\n") + "\n")
    }

    // MARK: - Helpers

    private static func scopeDescription(_ imagePaths: [String]) -> String {
        switch imagePaths.count {
        case 0: return "no image"
        case 1: return imagePaths[0]
        default: return "\(imagePaths.count) images"
        }
    }

    private static func terminated(_ text: String) -> String {
        text.hasSuffix("\n") ? text : text + "\n"
    }
}

/// Left-aligned columns separated by two spaces, no trailing whitespace.
struct TextTable {
    var header: [String]
    var rows: [[String]]

    func render() -> String {
        let allRows = [header] + rows
        let columnCount = header.count
        var widths = Array(repeating: 0, count: columnCount)
        for row in allRows {
            for (index, cell) in row.prefix(columnCount).enumerated() {
                widths[index] = max(widths[index], cell.count)
            }
        }
        var lines: [String] = []
        for row in allRows {
            var line = ""
            for (index, cell) in row.prefix(columnCount).enumerated() {
                let isLast = index == columnCount - 1
                // Padded by hand: `padding(toLength:)` counts UTF-16 units
                // while the widths above count characters, so a cell holding
                // anything outside the basic plane — one flag emoji is enough —
                // is cut mid-surrogate instead of padded.
                line += isLast ? cell : cell + String(repeating: " ", count: max(0, widths[index] + 2 - cell.count))
            }
            lines.append(line.trimmingTrailingSpaces())
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension String {
    func trimmingTrailingSpaces() -> String {
        var result = self
        while result.hasSuffix(" ") {
            result.removeLast()
        }
        return result
    }
}
