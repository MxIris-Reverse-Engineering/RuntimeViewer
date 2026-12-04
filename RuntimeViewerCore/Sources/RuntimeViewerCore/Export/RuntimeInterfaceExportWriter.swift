import Foundation

enum RuntimeInterfaceExportWriter {
    struct WriteResult {
        var writtenCount: Int = 0
        var failedItems: [(item: RuntimeInterfaceExportItem, error: any Error)] = []
    }

    /// Writes the interfaces of one group: all of them into
    /// `<imageName>.<extension>` in the single-file format, each into a file
    /// of its own under the group's directory in the directory format.
    /// `items` are the group's, in the order they are written.
    static func write(
        _ items: [RuntimeInterfaceExportItem],
        as group: RuntimeInterfaceExportItem.Group,
        format: RuntimeInterfaceExportConfiguration.Format,
        to directory: URL,
        imageName: String
    ) throws -> WriteResult {
        switch format {
        case .singleFile:
            let combined = items.map(\.plainText).joined(separator: "\n\n")
            let file = directory.appendingPathComponent("\(imageName).\(group.singleFileExtension)")
            try combined.write(to: file, atomically: true, encoding: .utf8)
            return WriteResult(writtenCount: items.count)
        case .directory:
            var result = WriteResult()
            let groupDirectory = directory.appendingPathComponent(group.directoryName)
            try FileManager.default.createDirectory(at: groupDirectory, withIntermediateDirectories: true)
            for (item, fileName) in zip(items, uniqueFileNames(for: items)) {
                do {
                    let file = groupDirectory.appendingPathComponent(fileName)
                    try item.plainText.write(to: file, atomically: true, encoding: .utf8)
                    result.writtenCount += 1
                } catch {
                    result.failedItems.append((item: item, error: error))
                }
            }
            return result
        }
    }

    /// The name each item is written under in the directory format, in the order of `items`
    /// (CA.42 of the 2026-12-04 codebase audit). A name comes from an object's display name,
    /// which leaves out a Swift private type's discriminator, and APFS does not tell names apart
    /// by case: a name an earlier item took gets the first free `-2`, `-3`, … before its
    /// extension — never a name another item has of its own — so no interface is written over
    /// another.
    static func uniqueFileNames(for items: [RuntimeInterfaceExportItem]) -> [String] {
        let suggestedFileNames = items.map(\.suggestedFileName)
        let ownFileNames = Set(suggestedFileNames.map { $0.lowercased() })
        var takenFileNames: Set<String> = []
        return suggestedFileNames.map { suggestedFileName in
            if takenFileNames.insert(suggestedFileName.lowercased()).inserted {
                return suggestedFileName
            }
            let pathExtension = (suggestedFileName as NSString).pathExtension
            let baseName = (suggestedFileName as NSString).deletingPathExtension
            var attempt = 2
            while true {
                let suffix = "-\(attempt)" + (pathExtension.isEmpty ? "" : ".\(pathExtension)")
                var trimmedBaseName = baseName
                while !trimmedBaseName.isEmpty, (trimmedBaseName + suffix).utf8.count > RuntimeObject.maxFileNameByteLength {
                    trimmedBaseName.removeLast()
                }
                let candidate = trimmedBaseName + suffix
                if !ownFileNames.contains(candidate.lowercased()), takenFileNames.insert(candidate.lowercased()).inserted {
                    return candidate
                }
                attempt += 1
            }
        }
    }

    static func writeMetadata(
        _ metadata: RuntimeInterfaceExportMetadata,
        to directory: URL
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let readmeURL = directory.appendingPathComponent("README.md")
        try metadata.makeREADME().write(to: readmeURL, atomically: true, encoding: .utf8)
    }
}
