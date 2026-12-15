import Testing
import RuntimeViewerCrossReferences

/// `swift test --traits SwiftDisassembler` in RuntimeViewerCommandLine passes the trait on to RuntimeViewerCore, so
/// the tests run against a build with the cross-reference analysis; without it they run against the
/// open-source build (proposal `cross-references-official-builds-only`).
@Suite("RuntimeViewerCommandLine forwards the SwiftDisassembler trait")
struct SwiftDisassemblerTraitForwardingTests {
    @Test("the tests build the analysis exactly when they are run with the trait")
    func packageTestsTakeTheTraitThroughForwarding() {
        #if SwiftDisassembler
        let packageTraitIsOn = true
        #else
        let packageTraitIsOn = false
        #endif
        #expect(RuntimeCrossReferences.isAvailable == packageTraitIsOn)
    }
}
