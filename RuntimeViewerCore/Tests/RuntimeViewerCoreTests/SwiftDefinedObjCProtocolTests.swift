import MachOKit
import Foundation
import Testing
@testable import RuntimeViewerCore

/// Renamed with `@objc(…)`, so its runtime name reads like any clang
/// protocol's and only the Swift bit of its record says where it was written.
@objc(RuntimeViewerCoreTestsRenamedSwiftProtocol)
protocol RenamedSwiftObjCProtocolFixture {
    func renamedRequirement()
}

/// Listed under the runtime name Swift gives it, `_TtP<module><name>_`.
@objc
protocol MangledSwiftObjCProtocolFixture {
    func mangledRequirement()
}

/// `RuntimeObject.Properties.isSwiftProtocol`: which Objective-C protocols an
/// image lists were defined in Swift.
///
/// The rule is MachOObjCSection's, and tested there. That its answer reaches
/// `RuntimeObject` is pinned on the two protocols this test bundle declares
/// above, through both of the section's factories: `allObjects()` feeds the
/// sidebar, `makeRuntimeObject(forProtocolName:)` the Inspector's relationship
/// rows.
@Suite
struct SwiftDefinedObjCProtocolTests {
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    /// The runtime names the two fixtures are listed under, written out:
    /// `NSStringFromProtocol` hands back the name the Objective-C runtime
    /// demangles a `_TtP…_` name to, not the name the record carries.
    private static let fixtureNames = [
        "RuntimeViewerCoreTestsRenamedSwiftProtocol",
        "_TtP22RuntimeViewerCoreTests31MangledSwiftObjCProtocolFixture_",
    ]

    /// The section of this test bundle, where the two fixtures are declared.
    private func testBundleSection() async throws -> RuntimeObjCSection<RuntimeLoadedImageReading> {
        var information = Dl_info()
        try #require(dladdr(#dsohandle, &information) != 0)
        let path = String(cString: try #require(information.dli_fname))
        return try await RuntimeObjCSectionFactory().section(for: path).section
    }

    @Test("the fixtures reach the runtime under the names the suite looks them up by")
    func fixturesKeepTheirNames() {
        // The renamed one carries no trace of Swift, so only the bit can mark it.
        #expect(NSStringFromProtocol(RenamedSwiftObjCProtocolFixture.self) == Self.fixtureNames[0])
        // The runtime demangles the other one's record name for display.
        #expect(NSStringFromProtocol(MangledSwiftObjCProtocolFixture.self) == "RuntimeViewerCoreTests.MangledSwiftObjCProtocolFixture")
    }

    @Test("allObjects marks the protocols this bundle declares in Swift")
    func allObjectsMarksSwiftProtocols() async throws {
        let section = try await testBundleSection()
        let objectsByName = Dictionary(
            (try await section.allObjects()).map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for name in Self.fixtureNames {
            let object = try #require(objectsByName[name], "\(name) is not listed")
            #expect(object.kind == .objc(.type(.protocol)))
            #expect(object.properties.contains(.isSwiftProtocol), "\(name) should be marked")
        }
    }

    @Test("makeRuntimeObject agrees with allObjects")
    func relationshipRowCarriesTheSameMark() async throws {
        let section = try await testBundleSection()

        for name in Self.fixtureNames {
            let object = try #require(await section.makeRuntimeObject(forProtocolName: name))
            #expect(object.properties.contains(.isSwiftProtocol), "\(name) should be marked")
        }
    }

    @Test("a protocol written in Objective-C stays unmarked in a real image")
    func objectiveCProtocolStaysUnmarked() async throws {
        let section = try await RuntimeObjCSectionFactory().section(for: Self.foundationPath).section

        let copying = try #require(await section.makeRuntimeObject(forProtocolName: "NSCopying"))
        #expect(!copying.properties.contains(.isSwiftProtocol))
    }
}
