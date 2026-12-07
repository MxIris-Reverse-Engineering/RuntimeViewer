import Foundation
@_spi(Internals) import Demangling

/// Keeps swift-demangling off its macOS 26 code path in a process whose Swift runtime lacks it.
///
/// swift-demangling borrows a mangled name through `String.utf8Span`, behind
/// `#available(macOS 26, …, macCatalyst 26, *)`. The services' plugin is macOS code, and the Mac
/// Catalyst service and helper run it in a Mac Catalyst process, where on macOS 15 that check comes
/// out true: the call then goes to a getter that macOS 15's libswiftCore does not export, a weak
/// import bound to address 0, and the Mac Catalyst service crashed as soon as it demangled
/// UIKitCore's symbols. Whether the getter exists is what the check stands for, so this asks the
/// runtime directly and, when the getter is missing, puts the library on its legacy path — the path
/// the check picks in a macOS process on macOS 15 anyway.
///
/// The service plugin calls `prepareThisProcess()` as it is loaded, before anything demangles. No
/// other process needs it: in a macOS process the check gives the right answer.
public enum RuntimeSwiftDemanglingRuntime {
    /// The mangled name of `String.utf8Span`'s getter, which libswiftCore exports from macOS 26 on.
    static let utf8SpanGetterSymbolName = "$sSS8utf8Spans04UTF8B0Vvg"

    /// Whether the Swift runtime this process runs exports `String.utf8Span`.
    static var runtimeExportsUTF8Span: Bool {
        dlsym(searchingEveryLoadedImage, utf8SpanGetterSymbolName) != nil
    }

    /// `RTLD_DEFAULT`, which Swift does not import: `((void *) -2)` in `<dlfcn.h>`.
    private static var searchingEveryLoadedImage: UnsafeMutableRawPointer? {
        UnsafeMutableRawPointer(bitPattern: -2)
    }

    /// Puts swift-demangling on its legacy path when the Swift runtime lacks `String.utf8Span`, and
    /// returns whether it did.
    @discardableResult
    public static func prepareThisProcess() -> Bool {
        guard !runtimeExportsUTF8Span else { return false }
        DemanglingRuntimePath.forcesLegacyPath = true
        return true
    }
}
