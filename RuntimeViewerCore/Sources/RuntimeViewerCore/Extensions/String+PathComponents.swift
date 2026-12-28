import Foundation

extension String {
    /// Human-readable image name without dropping reverse-DNS bundle or
    /// compartment identifier components: `"/usr/lib/libobjc.A.dylib"` becomes
    /// `"libobjc.A"`, while `"com.apple.iokit.IOSurface"` and
    /// `"APP/com.apple.exclave.service"` stay intact.
    public var runtimeImageDisplayName: String {
        let knownBinaryExtensions: Set<String> = ["dylib", "so", "a", "o"]
        if contains("/") {
            let lastComponent = (self as NSString).lastPathComponent
            if hasPrefix("/") {
                return (lastComponent as NSString).deletingPathExtension
            }
            let pathExtension = (lastComponent as NSString).pathExtension.lowercased()
            if knownBinaryExtensions.contains(pathExtension) {
                return (lastComponent as NSString).deletingPathExtension
            }
            return lastComponent
        }
        let pathExtension = (self as NSString).pathExtension.lowercased()
        if knownBinaryExtensions.contains(pathExtension) {
            return (self as NSString).deletingPathExtension
        }
        return self
    }
}
