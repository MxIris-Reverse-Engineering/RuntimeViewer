import Foundation
import Testing
@testable import RuntimeViewerCore
import RuntimeViewerCommunication

#if MachOKernelCache && os(macOS)
@Suite("RuntimeKernelCacheCPlusPlusTests")
struct RuntimeKernelCacheCPlusPlusTests {
    @Test("IOSurfaceRoot prints IOKit header, jumps across kexts to IOService, resolves hierarchy, subclasses, and member addresses")
    func hostKernelCacheCrossKextNavigationAndInspection() async throws {
        guard FileManager.default.fileExists(atPath: "/System/Volumes/Preboot") else {
            return
        }
        let file = try #require(
            try RuntimeKernelCache.runtimeFile(),
            "host Preboot kernelcache must resolve on macOS hosts with /System/Volumes/Preboot"
        )
        let engine = try RuntimeEngine(reading: file, source: .kernelCache, engineID: "RuntimeKernelCacheCPlusPlusTests.host")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let surfaceObjects = try await engine.objects(in: "com.apple.iokit.IOSurface", includesCPlusPlusObjects: true)
        let surfaceRoot = try #require(Self.flattened(surfaceObjects).first { $0.name == "IOSurfaceRoot" })

        var options = RuntimeObjectInterface.GenerationOptions()
        options.objcHeaderOptions.addMethodIMPAddressComments = true
        let surfaceInterface = try #require(try await engine.interface(for: surfaceRoot, options: options))
        let surfaceText = surfaceInterface.interfaceString.string
        #expect(surfaceText.contains("com.apple.iokit.IOSurface"))
        #expect(surfaceText.contains("metaclass 0x"))
        #expect(surfaceText.contains("size 0x"))
        #expect(surfaceText.contains("vtable 0x"))
        #expect(surfaceText.contains("Recovered from IOKit OSMetaClass metadata."))
        #expect(!surfaceText.contains("typeinfo 0x"))
        #expect(surfaceText.contains("class IOSurfaceRoot : public IOService"))

        // Its own symbols name everything but what is not there to name, and
        // nothing had to be inferred.
        #expect(surfaceText.components(separatedBy: "\n").filter { $0.contains("/* unnamed */") }.allSatisfy { $0.contains("= 0;") || $0.contains("= delete;") })
        #expect(!surfaceText.contains("Method names are inferred"))

        // 1. Cross-kext jump: clicking base token "IOService" inside com.apple.iokit.IOSurface
        //    lands on IOService defined in com.apple.kernel.
        let ioServiceRef = RuntimeObject(
            name: "IOService",
            displayName: "IOService",
            kind: .cPlusPlus(.class),
            imagePath: "com.apple.iokit.IOSurface",
            children: []
        )
        let jumpedInterface = try #require(try await engine.interface(for: ioServiceRef, options: options))
        #expect(jumpedInterface.object.imagePath == "com.apple.kernel")
        #expect(jumpedInterface.object.name == "IOService")
        #expect(jumpedInterface.interfaceString.string.contains("class IOService : public IORegistryEntry"))

        // 2. Full primary base chain across kext boundary into com.apple.kernel.
        let hierarchy = try await engine.hierarchy(for: surfaceRoot)
        #expect(hierarchy.prefix(4) == ["IOSurfaceRoot", "IOService", "IORegistryEntry", "OSObject"])
        #expect(hierarchy.count >= 4)

        let superclassChain = try await engine.superclassChain(for: surfaceRoot)
        #expect(superclassChain.map(\.name).prefix(3) == ["IOService", "IORegistryEntry", "OSObject"])
        #expect(superclassChain.first?.object?.imagePath == "com.apple.kernel")

        // 3. Cross-loaded-section subclasses: IOService relationships include IOSurfaceRoot
        //    from the already-loaded com.apple.iokit.IOSurface section.
        let kernelObjects = try await engine.objects(in: "com.apple.kernel", includesCPlusPlusObjects: true)
        let ioServiceObject = try #require(Self.flattened(kernelObjects).first { $0.name == "IOService" })
        let relationships = try await engine.relationships(for: ioServiceObject)
        #expect(relationships.subclasses.contains { $0.name == "IOSurfaceRoot" && $0.imagePath == "com.apple.iokit.IOSurface" })

        // 4. Member addresses for C++ classes return non-empty vtable / member entries
        //    and support case-insensitive substring filtering.
        let allMembers = try await engine.memberAddresses(for: surfaceRoot, memberName: nil)
        #expect(!allMembers.isEmpty)
        #expect(allMembers.contains { $0.address.hasPrefix("0x") })
        let filteredMembers = try await engine.memberAddresses(for: surfaceRoot, memberName: "start")
        #expect(!filteredMembers.isEmpty)
        #expect(filteredMembers.allSatisfy {
            $0.name.lowercased().contains("start") || $0.symbolName.lowercased().contains("start")
        })
    }

    /// Set `MACHOKERNELCACHE_STRIPPED_KERNELCACHE` to a kernelcache without
    /// symbols, an iOS release's for one.
    @Test("a kernelcache without symbols prints method names matched against this Mac's kernel", .enabled(if: ProcessInfo.processInfo.environment["MACHOKERNELCACHE_STRIPPED_KERNELCACHE"] != nil))
    func strippedKernelCachePrintsInferredMethodNames() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["MACHOKERNELCACHE_STRIPPED_KERNELCACHE"])
        let file = try RuntimeFile(contentsOf: URL(fileURLWithPath: path))
        let engine = try RuntimeEngine(reading: file, source: .kernelCache, engineID: "RuntimeKernelCacheCPlusPlusTests.stripped")
        try await engine.connect()
        defer { Task { await engine.stop() } }

        let objects = try await engine.objects(in: "com.apple.iokit.IOSurface", includesCPlusPlusObjects: true)
        let surfaceRoot = try #require(Self.flattened(objects).first { $0.name == "IOSurfaceRoot" })
        let text = try #require(try await engine.interface(for: surfaceRoot, options: .init())).interfaceString.string
        print(text.components(separatedBy: "\n").prefix(14).joined(separator: "\n"))
        #expect(text.contains("// Method names are inferred"))
        #expect(text.contains("virtual ~IOSurfaceRoot()"))
        #expect(!text.contains("~OSObject"))
        #expect(!text.contains("/* unnamed */"))
        let members = try await engine.memberAddresses(for: surfaceRoot, memberName: "newUserClient")
        #expect(!members.isEmpty)
    }

    private static func flattened(_ objects: [RuntimeObject]) -> [RuntimeObject] {
        objects.flatMap { [$0] + flattened($0.children) }
    }
}
#endif
