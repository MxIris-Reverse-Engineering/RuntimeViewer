import Foundation
import Testing
import Semantic
import RuntimeViewerCore
import RuntimeViewerSettings
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// How the application layer shows C++ objects (proposal `cplusplus-objects`):
/// their group in the Filter Scope, their glyphs and the links in their
/// interfaces.
@Suite("C++ objects in the application layer")
@MainActor
struct CPlusPlusPresentationTests {
    @Test("the Filter Scope has a C++ group, between C and Objective-C, holding classes and namespaces")
    func filterScopeHasCPlusPlusGroup() {
        #expect(RuntimeObjectScope.KindGroup.allCases == [.c, .cPlusPlus, .objectiveC, .swift])
        #expect(RuntimeObjectScope.KindGroup.cPlusPlus.title == "C++")
        #expect(RuntimeObjectScope.KindGroup.cPlusPlus.kinds == [.cPlusPlus(.class), .cPlusPlus(.namespace)])
        #expect(RuntimeObjectScope.KindGroup.of(.cPlusPlus(.namespace)) == .cPlusPlus)
        #expect(RuntimeObjectScope.allRepresentableKinds.isSuperset(of: [.cPlusPlus(.class), .cPlusPlus(.namespace)]))
    }

    @Test("a scope remembered before C++ objects lets them through")
    func rememberedScopeLetsCPlusPlusThrough() throws {
        // What a release before C++ objects stored: the kinds it left out, none of them C++.
        let excludedKinds = String(decoding: try JSONEncoder().encode([RuntimeObjectKind.swift(.extension(.struct))]), as: UTF8.self)
        let remembered = try JSONDecoder().decode(RuntimeObjectScope.self, from: Data(#"{"excludedKinds":\#(excludedKinds)}"#.utf8))
        #expect(!remembered.includedKinds.contains(.swift(.extension(.struct))))
        #expect(remembered.includedKinds.contains(.cPlusPlus(.class)))
        #expect(remembered.includedKinds.contains(.cPlusPlus(.namespace)))
    }

    @Test("the Filter Scope draws no checkbox for class template nodes")
    func filterScopeOffersNoCheckboxForClassTemplates() throws {
        #expect(!RuntimeObjectScope.allRepresentableKinds.contains(.cPlusPlus(.classTemplate)))
        #expect(!RuntimeObjectScope.KindGroup.cPlusPlus.kinds.contains(.cPlusPlus(.classTemplate)))
        // A scope that leaves out other kinds stores no class template among them.
        var scope = RuntimeObjectScope()
        scope.toggleKind(.swift(.extension(.struct)))
        let encoded = String(decoding: try JSONEncoder().encode(scope), as: UTF8.self)
        #expect(!encoded.contains("classTemplate"))
    }

    @Test("a class template node stays while one of its specializations passes the scope")
    func classTemplateNodeStaysWhileOneOfItsSpecializationsPasses() {
        let imagePath = "/usr/lib/libc++.1.dylib"
        let specialization = RuntimeObject(name: "std::__1::vector<int>", displayName: "vector<int>", kind: .cPlusPlus(.class), imagePath: imagePath, children: [])
        let template = RuntimeObject(name: "std::__1::vector", displayName: "vector", kind: .cPlusPlus(.classTemplate), imagePath: imagePath, children: [specialization])
        var classesOnly = RuntimeObjectScope()
        classesOnly.includedKinds = [.cPlusPlus(.class)]
        #expect(!classesOnly.passes(template))
        #expect(classesOnly.matchesRecursively(template))
        var namespacesOnly = RuntimeObjectScope()
        namespacesOnly.includedKinds = [.cPlusPlus(.namespace)]
        #expect(!namespacesOnly.matchesRecursively(template))
        #expect(RuntimeObjectScope().matchesRecursively(template))
    }

    @Test("C++ classes and namespaces are a purple C and N")
    func cPlusPlusIconsArePurpleCAndN() {
        let classGlyph = RuntimeObjectIcon.glyph(for: .cPlusPlus(.class))
        let namespaceGlyph = RuntimeObjectIcon.glyph(for: .cPlusPlus(.namespace))
        #expect(classGlyph.text == "C")
        #expect(classGlyph.color == .purple)
        #expect(namespaceGlyph.text == "N")
        #expect(namespaceGlyph.color == .purple)
    }

    @Test("a C++ class template node is a purple T, apart from a Swift typealias's blue T")
    func cPlusPlusClassTemplateGlyphIsAPurpleT() {
        let templateGlyph = RuntimeObjectIcon.glyph(for: .cPlusPlus(.classTemplate))
        #expect(templateGlyph.text == "T")
        #expect(templateGlyph.color == .purple)
        #expect(RuntimeObjectIcon.glyph(for: .swift(.type(.typeAlias))).color != templateGlyph.color)
    }

    @Test("a C++ interface links class tokens to classes and other type tokens to namespaces, by their full names")
    func cPlusPlusLinkTargetsAreClassesAndNamespaces() throws {
        let owner = Fixtures.runtimeObject(name: "ui::Widget", kind: .cPlusPlus(.class), imagePath: TestImages.libobjc)
        let semanticString = SemanticString {
            Keyword("class")
            Standard(" ")
            TypeDeclaration(kind: .class, "ui::Widget")
            Standard(" : ")
            TypeName(kind: .class, "ui::View")
            Standard(" {}\n")
            TypeName(kind: .other, "ui::detail")
        }
        .frozen()
        let links = ContentInterface.links(in: semanticString, of: owner)
        #expect(links.map(\.target.name) == ["ui::Widget", "ui::View", "ui::detail"])
        #expect(links.map(\.target.kind) == [.cPlusPlus(.class), .cPlusPlus(.class), .cPlusPlus(.namespace)])
        #expect(links.allSatisfy { $0.target.imagePath == owner.imagePath })
    }

    @Test("a C++ page links the struct and protocol tokens of its data members to C structs and Objective-C protocols")
    func aCPlusPlusPageLinksStructsAndProtocols() throws {
        let owner = Fixtures.runtimeObject(name: "_NUIGridArrangement", kind: .cPlusPlus(.class), imagePath: TestImages.libobjc)
        // The data members a C++ page takes from Objective-C type encodings,
        // printed by the Objective-C section with its tokens.
        let semanticString = SemanticString {
            Keyword("class")
            Standard(" ")
            TypeDeclaration(kind: .class, "_NUIGridArrangement")
            Standard(" {\n    id<")
            TypeName(kind: .protocol, "_NUIGridArrangementContainer")
            Standard("> container;\n    struct ")
            TypeName(kind: .struct, "_NUIGridArrangementCell")
            Standard(" * __begin_;\n    ")
            TypeName(kind: .class, "NSView")
            Standard(" * view;\n};")
        }
        .frozen()
        let links = ContentInterface.links(in: semanticString, of: owner)
        #expect(links.map(\.target.name) == ["_NUIGridArrangement", "_NUIGridArrangementContainer", "_NUIGridArrangementCell", "NSView"])
        #expect(links.map(\.target.kind) == [.cPlusPlus(.class), .objc(.type(.protocol)), .c(.struct), .cPlusPlus(.class)])
        #expect(links.allSatisfy { $0.target.imagePath == owner.imagePath })
    }
}
