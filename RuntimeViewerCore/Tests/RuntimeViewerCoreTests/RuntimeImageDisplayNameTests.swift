import RuntimeViewerCore
import Testing

@Suite("runtimeImageDisplayName")
struct RuntimeImageDisplayNameTests {
    @Test("runtimeImageDisplayName preserves reverse-DNS bundle identifiers while trimming binary extensions")
    func runtimeImageDisplayNameNormalization() {
        #expect("/usr/lib/libobjc.A.dylib".runtimeImageDisplayName == "libobjc.A")
        #expect("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit".runtimeImageDisplayName == "AppKit")
        #expect("com.apple.kernel".runtimeImageDisplayName == "com.apple.kernel")
        #expect("com.apple.iokit.IOSurface".runtimeImageDisplayName == "com.apple.iokit.IOSurface")
        #expect("libExample.dylib".runtimeImageDisplayName == "libExample")
    }
}
