import Foundation
import Testing
import MachOKit
import MachOKitExtensions
import CPlusPlusSymbols
import Semantic
@testable import RuntimeViewerCore

/// What a C++ section prints of a class whose virtual functions have inferred
/// names, on made-up classes a provider adds to one image: the kernelcaches
/// that have such classes are not on every Mac.
///
/// Part of the serialized suite because registering a provider drops every
/// index the process-wide class store holds.
extension CPlusPlusSectionTests {
    /// Loaded into every process, and without a C++ class of its own.
    private static let fixtureImagePath = "/usr/lib/system/libsystem_kernel.dylib"

    private struct FixtureProvider: CPlusPlusClassProviding {
        let identifier = "RuntimeViewerCoreTests.CPlusPlusInferredNames"

        func supplementalClasses(in machO: any MachORepresentableWithCache, symbolStore: CPlusPlusSymbolIndexStore) -> [CPlusPlusSupplementalClass] {
            guard machO.imagePath == CPlusPlusSectionTests.fixtureImagePath else { return [] }
            func fixtureClass(named name: String, offset: Int, bases: [CPlusPlusSupplementalClass.Base], declaredFunctionNames: [Int: String]) -> CPlusPlusSupplementalClass {
                CPlusPlusSupplementalClass(
                    qualifiedName: name,
                    scopePath: [name],
                    baseName: name,
                    mangledTypeName: "\(name.utf8.count)\(name)",
                    primaryOffset: offset,
                    metadataKind: .virtualTableSymbol,
                    bases: bases,
                    virtualTables: [
                        CPlusPlusSupplementalVirtualTable(
                            addressPointOffset: offset + 0x10,
                            offsetToTop: 0,
                            slots: [.function(offset: offset + 0x20), .function(offset: offset + 0x30)],
                            declaredFunctionNames: declaredFunctionNames
                        ),
                    ]
                )
            }
            return [
                fixtureClass(named: "FixtureBase", offset: 0x1000, bases: [], declaredFunctionNames: [0: "__ZN11FixtureBaseD1Ev", 1: "__ZN11FixtureBase5startEi"]),
                fixtureClass(
                    named: "FixtureDerived",
                    offset: 0x2000,
                    bases: [.init(qualifiedName: "FixtureBase", mangledTypeName: "11FixtureBase", target: .sameImage(offset: 0x1000))],
                    declaredFunctionNames: [:]
                ),
                fixtureClass(named: "FixtureUnnamed", offset: 0x3000, bases: [], declaredFunctionNames: [:]),
            ]
        }
    }

    private static func fixtureSection() throws -> RuntimeCPlusPlusSection<RuntimeLoadedImageReading> {
        CPlusPlusClassProviderRegistry.shared.register(FixtureProvider())
        let image = try #require(DyldUtilities.machOImage(forPath: fixtureImagePath))
        return RuntimeCPlusPlusSection<RuntimeLoadedImageReading>(imagePath: fixtureImagePath, machO: image, dependencySearchPaths: [])
    }

    private static func fixtureText(ofClassNamed name: String, in section: RuntimeCPlusPlusSection<RuntimeLoadedImageReading>) async throws -> String {
        let object = try #require(Self.flattened(await section.allObjects())[name])
        return try await section.interface(for: object, options: .init(), dataMembers: nil).interfaceString.string
    }

    @Test("a class with inferred names notes them, its subclass too, and calls the destructor its own")
    func inferredNamesArePrintedAndNoted() async throws {
        let section = try Self.fixtureSection()
        let base = try await Self.fixtureText(ofClassNamed: "FixtureBase", in: section)
        #expect(base.contains("Method names are inferred"))
        #expect(base.contains("virtual ~FixtureBase();"))
        #expect(base.contains("virtual start(int);"))

        let derived = try await Self.fixtureText(ofClassNamed: "FixtureDerived", in: section)
        #expect(derived.contains("Method names are inferred"))
        #expect(derived.contains("virtual ~FixtureDerived();"))
        #expect(!derived.contains("~FixtureBase"))
        #expect(derived.contains("virtual start(int);"))
    }

    @Test("a class whose functions stay unnamed notes nothing")
    func unnamedFunctionsAreNotNoted() async throws {
        let text = try await Self.fixtureText(ofClassNamed: "FixtureUnnamed", in: Self.fixtureSection())
        #expect(text.contains("/* unnamed */"))
        #expect(!text.contains("Method names are inferred"))
    }

    @Test("member addresses go by the same names")
    func memberAddressesUseTheInferredNames() async throws {
        let section = try Self.fixtureSection()
        let object = try #require(Self.flattened(await section.allObjects())["FixtureDerived"])
        let names = await section.memberAddresses(for: object, memberName: nil).map(\.name)
        #expect(names == ["~FixtureDerived()", "start(int)"])
    }
}
