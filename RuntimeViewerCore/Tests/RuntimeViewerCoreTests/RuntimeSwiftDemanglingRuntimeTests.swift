import Testing
@testable import RuntimeViewerCore

/// `RuntimeSwiftDemanglingRuntime` decides from one symbol whether swift-demangling may take its
/// macOS 26 path. A misspelt name would quietly keep every process on the legacy path, so these run
/// on a Swift runtime that exports the getter and check that the lookup finds it.
@Suite("RuntimeSwiftDemanglingRuntime")
struct RuntimeSwiftDemanglingRuntimeTests {
    @Test("The Swift runtime of macOS 26 and later exports String.utf8Span under the name looked up")
    func utf8SpanGetterIsFoundOnModernRuntimes() {
        guard #available(macOS 26.0, *) else { return }
        #expect(RuntimeSwiftDemanglingRuntime.runtimeExportsUTF8Span)
    }

    @Test("Preparing a process whose runtime has String.utf8Span leaves swift-demangling on its modern path")
    func preparingAModernProcessChangesNothing() {
        guard #available(macOS 26.0, *) else { return }
        #expect(RuntimeSwiftDemanglingRuntime.prepareThisProcess() == false)
    }
}
