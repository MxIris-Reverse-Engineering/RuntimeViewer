import Darwin
import Foundation
import Testing

/// One recorded file of a baseline over the system's own images, next to this
/// source file. Its header names the macOS build the images came from, and it
/// is compared on that build alone.
struct SystemImageBaselineSnapshot {
    static let macOSBuildPrefix = "# macOS build: "

    let fileName: String

    private var url: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Snapshots", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    /// `nil` when there is no recorded file.
    var recordedMacOSBuild: String? {
        guard let recorded = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return recorded.split(separator: "\n").first { $0.hasPrefix(Self.macOSBuildPrefix) }.map { String($0.dropFirst(Self.macOSBuildPrefix.count)) }
    }

    static func currentMacOSBuild() throws -> String {
        var byteCount = 0
        try #require(sysctlbyname("kern.osversion", nil, &byteCount, nil, 0) == 0)
        var bytes = [UInt8](repeating: 0, count: byteCount)
        try #require(sysctlbyname("kern.osversion", &bytes, &byteCount, nil, 0) == 0)
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// The recorded sections, each beginning with its title, without the
    /// header, which names the reader.
    func recordedSections() throws -> [String] {
        try Array(String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n## ").dropFirst())
    }

    /// Writes `report` when nothing is recorded yet, and fails; otherwise fails
    /// on any difference, order and repetition included.
    func compare(with report: String) throws {
        guard let recorded = try? String(contentsOf: url, encoding: .utf8) else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try report.write(to: url, atomically: true, encoding: .utf8)
            Issue.record("No baseline existed; one was just written to \(url.path). Review it, commit it and run again: this failure is expected once.")
            return
        }
        guard recorded != report else { return }

        let recordedLines = recorded.components(separatedBy: "\n")
        let reportLines = report.components(separatedBy: "\n")
        let firstDifference = zip(recordedLines, reportLines).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(recordedLines.count, reportLines.count)
        func differingLine(of lines: [String]) -> String { lines.indices.contains(firstDifference) ? lines[firstDifference] : "(the end)" }
        let sectionTitle = recordedLines.prefix(firstDifference + 1).last { $0.hasPrefix("## ") } ?? "the header"
        let missingLines = Set(recordedLines).subtracting(reportLines).sorted()
        let unexpectedLines = Set(reportLines).subtracting(recordedLines).sorted()

        let reportURL = FileManager.default.temporaryDirectory.appendingPathComponent("actual-" + fileName)
        try report.write(to: reportURL, atomically: true, encoding: .utf8)
        Issue.record(
            """
            \(fileName) differs from line \(firstDifference + 1) on, in "\(sectionTitle)".
            Recorded there: \(differingLine(of: recordedLines))
            Answered there: \(differingLine(of: reportLines))
            All answers of this run: \(reportURL.path)
            Recorded only (\(missingLines.count)): \(missingLines.prefix(20).joined(separator: "; "))
            Answered only (\(unexpectedLines.count)): \(unexpectedLines.prefix(20).joined(separator: "; "))
            """
        )
    }
}
