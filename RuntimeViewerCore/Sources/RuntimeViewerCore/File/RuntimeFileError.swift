public import Foundation
import RuntimeViewerCommunication
import MachOKit
import MachODependencies

/// Why a file cannot be opened.
public enum RuntimeFileError: Error, LocalizedError, Sendable, Equatable {
    case unreadable(URL)
    case unsupportedContent(URL)
    case bundleWithoutExecutable(URL)
    /// A folder with no executable, dynamic library or bundle inside it or
    /// below it.
    case folderWithoutMachOFiles(URL)
    case noSupportedSlice(URL)
    case unreadableContent(URL, String)
    case dependencyCacheUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let url):
            "“\(url.lastPathComponent)” cannot be read."
        case .unsupportedContent(let url):
            if RuntimeKernelCache.isAvailable {
                "“\(url.lastPathComponent)” is not a Mach-O file, a bundle, a dyld shared cache or a kernelcache."
            } else {
                "“\(url.lastPathComponent)” is not a Mach-O file, a bundle or a dyld shared cache."
            }
        case .bundleWithoutExecutable(let url):
            "The bundle “\(url.lastPathComponent)” has no executable."
        case .folderWithoutMachOFiles(let url):
            "The folder “\(url.lastPathComponent)” holds no executable, library or bundle."
        case .noSupportedSlice(let url):
            "“\(url.lastPathComponent)” has no slice this Mac can read."
        case .unreadableContent(let url, let reason):
            "“\(url.lastPathComponent)” cannot be opened: \(reason)."
        case .dependencyCacheUnavailable(let description):
            "The dependency cache cannot be opened: \(description)."
        }
    }
}
