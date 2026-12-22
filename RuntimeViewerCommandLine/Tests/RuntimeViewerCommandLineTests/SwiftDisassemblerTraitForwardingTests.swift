import Testing
import RuntimeViewerCore
import RuntimeViewerCrossReferences

/// `swift test --traits SwiftDisassembler,MachOKernelCache,MachOExclaveKit` in RuntimeViewerCommandLine
/// passes all official traits on to RuntimeViewerCore, so the tests run against a build with cross
/// references, kernelcache support, and Exclave support; without them they run against the open-source build.
@Suite("RuntimeViewerCommandLine forwards official build traits")
struct SwiftDisassemblerTraitForwardingTests {
    @Test("the tests build cross references exactly when run with SwiftDisassembler")
    func packageTestsTakeTheTraitThroughForwarding() {
        #if SwiftDisassembler
        let packageTraitIsOn = true
        #else
        let packageTraitIsOn = false
        #endif
        #expect(RuntimeCrossReferences.isAvailable == packageTraitIsOn)
    }

    @Test("the tests build kernelcache support exactly when run with MachOKernelCache")
    func packageTestsTakeKernelCacheTraitThroughForwarding() {
        #if MachOKernelCache
        let packageTraitIsOn = true
        #else
        let packageTraitIsOn = false
        #endif
        #expect(RuntimeKernelCache.isAvailable == packageTraitIsOn)
    }

    @Test("the tests build Exclave support exactly when run with MachOExclaveKit")
    func packageTestsTakeExclaveKitTraitThroughForwarding() {
        #if MachOExclaveKit
        let packageTraitIsOn = true
        #else
        let packageTraitIsOn = false
        #endif
        #expect(RuntimeExclaveKit.isAvailable == packageTraitIsOn)
    }
}
