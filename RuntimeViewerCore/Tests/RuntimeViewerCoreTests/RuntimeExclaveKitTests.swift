import Testing
import RuntimeViewerCore

@Suite("RuntimeExclaveKit")
struct RuntimeExclaveKitTests {
    @Test("isAvailable matches the MachOExclaveKit trait and private module availability")
    func availabilityMatchesTrait() {
        #if canImport(MachOExclaveKit)
        let linksExclaveKit = true
        #else
        let linksExclaveKit = false
        #endif
        #if canImport(MachOExclaveKitTestingSupport)
        let linksExclaveKitTestingSupport = true
        #else
        let linksExclaveKitTestingSupport = false
        #endif
        #if MachOExclaveKit
        let traitIsOn = true
        #else
        let traitIsOn = false
        #endif
        #expect(RuntimeExclaveKit.isAvailable == traitIsOn)
        #expect(RuntimeExclaveKit.isAvailable == linksExclaveKit)
        #expect(RuntimeExclaveKit.isAvailable == linksExclaveKitTestingSupport)
    }
}
