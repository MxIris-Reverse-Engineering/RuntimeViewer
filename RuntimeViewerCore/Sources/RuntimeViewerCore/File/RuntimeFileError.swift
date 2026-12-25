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
    /// An `AEA1`-encrypted Apple Archive image (such as an IPSW `.dmg.aea`)
    /// that must be decrypted before RuntimeViewer can inspect it.
    case encryptedExclaveArchive(URL)
    /// An ExclaveCore bundle (`IMG4` / `IM4P(excl)` / `BUND`), which is only
    /// supported in official builds carrying `MachOExclaveKit`.
    case exclaveSupportUnavailableInThisBuild(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let url):
            "“\(url.lastPathComponent)” cannot be read."
        case .unsupportedContent(let url):
            switch (RuntimeKernelCache.isAvailable, RuntimeExclaveKit.isAvailable) {
            case (true, true):
                "“\(url.lastPathComponent)” is not a Mach-O file, a bundle, a dyld shared cache, a kernelcache or an ExclaveCore bundle."
            case (true, false):
                "“\(url.lastPathComponent)” is not a Mach-O file, a bundle, a dyld shared cache or a kernelcache."
            case (false, true):
                "“\(url.lastPathComponent)” is not a Mach-O file, a bundle, a dyld shared cache or an ExclaveCore bundle."
            case (false, false):
                "“\(url.lastPathComponent)” is not a Mach-O file, a bundle or a dyld shared cache."
            }
        case .bundleWithoutExecutable(let url):
            "The bundle “\(url.lastPathComponent)” has no executable."
        case .folderWithoutMachOFiles(let url):
            "The folder “\(url.lastPathComponent)” holds no executable, library, bundle or kernel extension."
        case .noSupportedSlice(let url):
            "“\(url.lastPathComponent)” has no slice this Mac can read."
        case .unreadableContent(let url, let reason):
            "“\(url.lastPathComponent)” cannot be opened: \(reason)."
        case .dependencyCacheUnavailable(let description):
            "The dependency cache cannot be opened: \(description)."
        case .encryptedExclaveArchive(let url):
            "“\(url.lastPathComponent)” is an encrypted Apple Archive (AEA1) image. Decrypt it first with “ipsw fw aea” before opening it."
        case .exclaveSupportUnavailableInThisBuild(let url):
            "“\(url.lastPathComponent)” is an ExclaveCore bundle, which is only supported in official builds of RuntimeViewer."
        }
    }
}
