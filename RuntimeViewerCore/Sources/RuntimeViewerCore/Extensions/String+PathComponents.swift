import Foundation

extension String {
    /// Human-readable image name without dropping reverse-DNS bundle
    /// identifier components: `"/usr/lib/libobjc.A.dylib"` becomes
    /// `"libobjc.A"`, while `"com.apple.iokit.IOSurface"` stays intact.
    public var runtimeImageDisplayName: String {
        if contains("/") {
            return (((self as NSString).lastPathComponent) as NSString).deletingPathExtension
        }
        let knownBinaryExtensions: Set<String> = ["dylib", "so", "a", "o"]
        let pathExtension = (self as NSString).pathExtension.lowercased()
        if knownBinaryExtensions.contains(pathExtension) {
            return (self as NSString).deletingPathExtension
        }
        return self
    }

    func removeFirstPathComponent() -> String {
        let isAbsolute = hasPrefix("/")
        var components = split(separator: "/", omittingEmptySubsequences: true)

        guard !components.isEmpty else {
            return isAbsolute ? "/" : ""
        }

        components.removeFirst()

        if components.isEmpty {
            return isAbsolute ? "/" : ""
        }

        return isAbsolute ? "/" + components.joined(separator: "/") : components.joined(separator: "/")
    }
}
