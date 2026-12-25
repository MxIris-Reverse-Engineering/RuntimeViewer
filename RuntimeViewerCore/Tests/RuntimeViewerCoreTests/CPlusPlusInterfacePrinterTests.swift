import Foundation
import Testing
import Semantic
import CPlusPlusSymbols
@testable import RuntimeViewerCore

@Suite("C++ interface printer")
struct CPlusPlusInterfacePrinterTests {
    private typealias Printer = CPlusPlusInterfacePrinter

    private static let destructor = Printer.Function(name: "~Widget")
    private static let draw = Printer.Function(name: "draw", parameters: "(int)", qualifiers: ["const"])

    private static func widget(
        bases: [Printer.Base] = [.init(qualifiedName: "ui::View", isVirtual: false, isPublic: true)],
        tables: [Printer.Table] = [],
        constructors: [Printer.Member] = [],
        functions: [Printer.Member] = [],
        variables: [Printer.Variable] = [],
        declared: [Printer.Declared] = []
    ) -> Printer.ClassDeclaration {
        var declaration = Printer.ClassDeclaration(qualifiedName: "ui::Widget", imageName: "UIKitCore", typeInfoAddress: "0x100", virtualTableAddress: "0x200")
        declaration.bases = bases
        declaration.tables = tables
        declaration.constructorsAndDestructors = constructors
        declaration.memberFunctions = functions
        declaration.variables = variables
        declaration.declaredTypes = declared
        return declaration
    }

    private static func text(_ declaration: Printer.ClassDeclaration, showsAddresses: Bool = true) -> String {
        Printer(showsAddresses: showsAddresses).interface(of: declaration).string
    }

    /// The text of every span of `type`.
    private static func spans(of type: SemanticType, in string: SemanticString) -> [String] {
        var spans: [String] = []
        string.enumerate { text, spanType in
            if spanType == type { spans.append(text) }
        }
        return spans
    }

    @Test("the named types of a signature print as class names, a template with its arguments as one")
    func signatureTypesPrintAsClassNames() {
        let returnType = "CA::Render::Layer"
        let parameters = "(std::__1::vector<CA::Foo> const&, int, CA::Render::Surface*)"
        // As the upstream orders them: by start, a template before its arguments.
        let parameterTypeRanges = ["std::__1::vector<CA::Foo>", "CA::Foo", "CA::Render::Surface"].compactMap { parameters.range(of: $0) }
        let function = Printer.Function(
            returnType: returnType,
            returnTypeRanges: [returnType.startIndex ..< returnType.endIndex],
            name: "make",
            parameters: parameters,
            parameterTypeRanges: parameterTypeRanges
        )
        let string = Printer(showsAddresses: false).interface(of: Self.widget(functions: [.init(function: function, addresses: [])]))
        #expect(string.string.contains("    CA::Render::Layer make(std::__1::vector<CA::Foo> const&, int, CA::Render::Surface*);\n"))
        #expect(Self.spans(of: .type(.class, .name), in: string) == ["ui::View", "CA::Render::Layer", "std::__1::vector<CA::Foo>", "CA::Render::Surface"])
    }

    @Test("a class prints its bases with virtual and their access")
    func classPrintsBasesWithVirtualAndAccess() {
        let text = Self.text(Self.widget(bases: [
            .init(qualifiedName: "ui::View", isVirtual: false, isPublic: true),
            .init(qualifiedName: "ui::Responder", isVirtual: true, isPublic: true),
            .init(qualifiedName: "detail::Mixin", isVirtual: false, isPublic: false),
        ]))
        #expect(text.contains("// UIKitCore · typeinfo 0x100 · vtable 0x200\n"))
        #expect(text.contains("class ui::Widget : public ui::View, virtual public ui::Responder, /* not public */ detail::Mixin {\n"))
        #expect(text.hasSuffix("};"))
    }

    @Test("a virtual destructor's two slots print as one line")
    func virtualDestructorSlotsCollapseIntoOneLine() {
        let text = Self.text(Self.widget(tables: [.init(offsetToTop: 0, slots: [
            .init(index: 0, function: Self.destructor, implementation: .address("0x10"), relation: .overrides("ui::View")),
            .init(index: 1, function: Self.destructor, implementation: .address("0x20"), relation: .overrides("ui::View")),
        ])]))
        #expect(text.contains("    virtual ~Widget();  // slots 0–1  0x10, 0x20  overrides ui::View\n"))
    }

    @Test("constructor variants print as one declaration with every address")
    func constructorVariantsCollapseIntoOneLine() {
        let text = Self.text(Self.widget(constructors: [.init(function: .init(name: "Widget"), addresses: ["0x30", "0x40"])]))
        #expect(text.contains("    // Constructors and destructors\n    Widget();  // 0x30, 0x40\n"))
    }

    @Test("a slot named through its base says whether it is inherited or overridden")
    func slotNamedThroughBaseSaysInheritedOrOverrides() {
        let text = Self.text(Self.widget(tables: [.init(offsetToTop: 0, slots: [
            .init(index: 2, function: Self.draw, implementation: .address("0x50"), relation: .overrides("ui::View")),
            .init(index: 3, function: .init(name: "layout"), implementation: .address("0x60"), relation: .inherited("ui::View")),
            .init(index: 4, function: .init(name: "update"), implementation: .address("0x70"), relation: nil),
        ])]))
        #expect(text.contains("virtual draw(int) const;  // slot 2  0x50  overrides ui::View\n"))
        #expect(text.contains("virtual layout();  // slot 3  0x60  inherited from ui::View\n"))
        #expect(text.contains("virtual update();  // slot 4  0x70\n"))
    }

    @Test("a slot nothing names prints its slot number")
    func unnamedSlotPrintsSlotNumberOnly() {
        let text = Self.text(Self.widget(tables: [.init(offsetToTop: 0, slots: [
            .init(index: 21, function: nil, implementation: .address("0x80"), relation: nil),
        ])]))
        #expect(text.contains("    virtual /* unnamed */;  // slot 21  0x80\n"))
    }

    @Test("pure and deleted slots print their markers")
    func pureAndDeletedSlotsPrintTheirMarkers() {
        let text = Self.text(Self.widget(tables: [.init(offsetToTop: 0, slots: [
            .init(index: 0, function: Self.draw, implementation: .pureVirtual, relation: nil),
            .init(index: 1, function: nil, implementation: .deletedVirtual, relation: nil),
        ])]))
        #expect(text.contains("virtual draw(int) const = 0;  // slot 0\n"))
        #expect(text.contains("virtual /* unnamed */ = delete;  // slot 1\n"))
    }

    @Test("a secondary table names the base subobject it belongs to")
    func secondaryTableNamesItsSubobject() {
        let text = Self.text(Self.widget(tables: [
            .init(offsetToTop: 0, slots: [.init(index: 0, function: Self.draw, implementation: .address("0x90"), relation: nil)]),
            .init(offsetToTop: -16, subobjectClassName: "ui::Responder", slots: [.init(index: 0, function: .init(name: "respond"), implementation: .imported(installName: "/usr/lib/libui.dylib"), relation: nil)]),
        ]))
        #expect(text.contains("// Virtual functions (secondary vtable for ui::Responder, offset-to-top -16)\n"))
        #expect(text.contains("virtual respond();  // slot 0  imported from /usr/lib/libui.dylib\n"))
    }

    @Test("a return type is printed only when the declaration has one")
    func returnTypePrintedOnlyWhenMangled() {
        let text = Self.text(Self.widget(functions: [
            .init(function: .init(returnType: "int", name: "get<int>", parameters: "()"), addresses: ["0xA0"]),
            .init(function: .init(name: "reset", parameters: "()", qualifiers: ["&&"]), addresses: ["0xB0"]),
        ]))
        #expect(text.contains("    int get<int>();  // 0xA0\n"))
        #expect(text.contains("    reset() &&;  // 0xB0\n"))
        #expect(!text.contains("static"))
        #expect(!text.contains("public:"))
    }

    @Test("without addresses, comments keep slot numbers and relations only")
    func addressCommentsFollowIMPAddressOption() {
        let text = Self.text(Self.widget(
            tables: [.init(offsetToTop: 0, slots: [.init(index: 2, function: Self.draw, implementation: .address("0x50"), relation: .overrides("ui::View"))])],
            functions: [.init(function: .init(name: "reset"), addresses: ["0xB0"])]
        ), showsAddresses: false)
        #expect(!text.contains("0x"))
        #expect(text.contains("// UIKitCore\n"))
        #expect(text.contains("virtual draw(int) const;  // slot 2  overrides ui::View\n"))
        #expect(text.contains("    reset();\n"))
    }

    @Test("a class only run-time type information shows says so")
    func typeInfoOnlyClassSaysSo() {
        var declaration = Self.widget()
        declaration.isRecoveredFromTypeInfoOnly = true
        declaration.hasNonUniqueTypeInfo = true
        let text = Self.text(declaration)
        #expect(text.contains("// Recovered from run-time type information only: no symbol of the image names the class.\n"))
        #expect(text.contains("// Its typeinfo is not unique: each image keeps a copy, compared by name.\n"))
    }

    @Test("a namespace prints its functions, variables and declarations")
    func namespacePrintsFunctionsVariablesAndChildren() {
        var declaration = Printer.NamespaceDeclaration(qualifiedName: "ui", imageName: "UIKitCore")
        declaration.functions = [.init(function: .init(name: "makeWidget", parameters: "(int)"), addresses: ["0xC0"])]
        declaration.variables = [.init(name: "gWidgetCount", addresses: ["0xD0"])]
        declaration.declared = [.init(qualifiedName: "ui::Widget", isClass: true), .init(qualifiedName: "ui::detail", isClass: false)]
        let text = Printer(showsAddresses: true).interface(of: declaration).string
        #expect(text == """
        // UIKitCore
        namespace ui {
            // Functions
            makeWidget(int);  // 0xC0

            // Variables
            gWidgetCount;  // 0xD0

            // Declared here
            class ui::Widget;
            namespace ui::detail {}
        }
        """)
    }

    @Test("the global namespace prints its members without braces")
    func globalNamespacePrintsWithoutBraces() {
        var declaration = Printer.NamespaceDeclaration(qualifiedName: "::", imageName: "libfoo", isGlobal: true)
        declaration.functions = [.init(function: .init(name: "foo"), addresses: ["0xE0"])]
        let text = Printer(showsAddresses: true).interface(of: declaration).string
        #expect(text == "// libfoo\n// Global namespace\n// Functions\nfoo();  // 0xE0\n")
    }

    @Test("an undetermined scope says so")
    func undeterminedScopeSaysSo() {
        var declaration = Printer.NamespaceDeclaration(qualifiedName: "helpers", imageName: "libfoo")
        declaration.isUndetermined = true
        let text = Printer(showsAddresses: true).interface(of: declaration).string
        #expect(text.contains("// No symbol name shows whether this is a namespace or a type.\nnamespace helpers {\n"))
    }

    @Test("a class template node prints its specializations, spelled in full")
    func classTemplatePrintsItsSpecializationsSpelledInFull() {
        var declaration = Printer.ClassTemplateDeclaration(qualifiedName: "std::__1::basic_string", imageName: "libc++.1")
        declaration.specializations = [
            .init(qualifiedName: "std::__1::basic_string<char, std::__1::char_traits<char>, std::__1::allocator<char>>", isClass: true),
            .init(qualifiedName: "std::__1::basic_string<wchar_t, std::__1::char_traits<wchar_t>, std::__1::allocator<wchar_t>>", isClass: true),
        ]
        let text = Printer(showsAddresses: true).interface(of: declaration).string
        #expect(text == """
        // libc++.1
        // Specializations of std::__1::basic_string
        class std::__1::basic_string<char, std::__1::char_traits<char>, std::__1::allocator<char>>;
        class std::__1::basic_string<wchar_t, std::__1::char_traits<wchar_t>, std::__1::allocator<wchar_t>>;

        """)
    }

    @Test("a class template node's specializations are class name tokens, which link to them")
    func classTemplateSpecializationTokensLinkToTheSpecializations() {
        var declaration = Printer.ClassTemplateDeclaration(qualifiedName: "Box", imageName: "libfoo")
        declaration.specializations = [
            .init(qualifiedName: "Box<int>", isClass: true),
            // A specialization the symbols leave undetermined is listed as what it is.
            .init(qualifiedName: "Box<char>", isClass: false),
        ]
        let string = Printer(showsAddresses: true).interface(of: declaration)
        #expect(Self.spans(of: .type(.class, .name), in: string) == ["Box<int>"])
        #expect(Self.spans(of: .type(.other, .name), in: string) == ["Box<char>"])
        #expect(string.string.contains("namespace Box<char> {}"))
    }

    @Test("type tokens carry the names in full, as the content pane looks them up")
    func typeTokensCarryQualifiedNames() {
        let string = Printer(showsAddresses: true).interface(of: Self.widget(declared: [
            .init(qualifiedName: "ui::Widget::Style", isClass: true),
            .init(qualifiedName: "ui::Widget::detail", isClass: false),
        ]))
        #expect(Self.spans(of: .type(.class, .declaration), in: string) == ["ui::Widget"])
        #expect(Self.spans(of: .type(.class, .name), in: string) == ["ui::View", "ui::Widget::Style"])
        #expect(Self.spans(of: .type(.other, .name), in: string) == ["ui::Widget::detail"])
    }

    // MARK: - Data members of Objective-C type encodings

    /// Two fields as MachOObjCSection prints a record's between its braces:
    /// one a line, indented one level, beginning and ending with a line break.
    private static func dataMembers() -> SemanticString {
        var string = SemanticString()
        string.append("\n", type: .standard)
        string.append("    ", type: .standard)
        string.append("struct", type: .keyword)
        string.append(" ", type: .standard)
        string.append("CGRect", type: .type(.struct, .name))
        string.append(" ", type: .standard)
        string.append("frame", type: .variable)
        string.append(";\n", type: .standard)
        string.append("    ", type: .standard)
        string.append("BOOL", type: .type(.other, .name))
        string.append(" ", type: .standard)
        string.append("hidden", type: .variable)
        string.append(";\n", type: .standard)
        return string
    }

    @Test("data members come first, under their comment, before the vtable and the member functions")
    func dataMembersComeFirstUnderTheirComment() {
        var declaration = Self.widget(
            tables: [.init(offsetToTop: 0, slots: [.init(index: 0, function: Self.draw, implementation: .address("0x50"), relation: nil)])],
            functions: [.init(function: .init(name: "reset"), addresses: ["0xB0"])]
        )
        declaration.dataMembers = Self.dataMembers()
        let string = Printer(showsAddresses: true).interface(of: declaration)
        #expect(string.string == """
        // UIKitCore · typeinfo 0x100 · vtable 0x200
        class ui::Widget : public ui::View {
            // Data members (from Objective-C type encodings)
            struct CGRect frame;
            BOOL hidden;

            // Virtual functions (primary vtable)
            virtual draw(int) const;  // slot 0  0x50

            // Member functions
            reset();  // 0xB0
        };
        """)
        // The members keep the semantic types their printer gave them.
        #expect(Self.spans(of: .type(.struct, .name), in: string) == ["CGRect"])
        #expect(Self.spans(of: .variable, in: string) == ["frame", "hidden"])
    }

    @Test("data members that do not begin or end with a line break still take lines of their own")
    func dataMembersWithoutSurroundingLineBreaksTakeLinesOfTheirOwn() {
        var declaration = Self.widget(bases: [])
        var members = SemanticString()
        members.append("    int x;", type: .standard)
        declaration.dataMembers = members
        #expect(Self.text(declaration, showsAddresses: false) == """
        // UIKitCore
        class ui::Widget {
            // Data members (from Objective-C type encodings)
            int x;
        };
        """)
        declaration.dataMembers = SemanticString()
        #expect(Self.text(declaration, showsAddresses: false) == """
        // UIKitCore
        class ui::Widget {
            // Data members (from Objective-C type encodings)
        };
        """)
    }

    @Test("a class claiming no record prints as before")
    func aClassWithoutRecordPrintsAsBefore() {
        let declaration = Self.widget(
            tables: [.init(offsetToTop: 0, slots: [.init(index: 0, function: Self.draw, implementation: .address("0x50"), relation: nil)])],
            functions: [.init(function: .init(name: "reset"), addresses: ["0xB0"])]
        )
        #expect(declaration.dataMembers == nil)
        #expect(!declaration.isKnownFromEncodingsOnly)
        #expect(!declaration.isUnion)
        #expect(Self.text(declaration) == """
        // UIKitCore · typeinfo 0x100 · vtable 0x200
        class ui::Widget : public ui::View {
            // Virtual functions (primary vtable)
            virtual draw(int) const;  // slot 0  0x50

            // Member functions
            reset();  // 0xB0
        };
        """)
    }

    @Test("a class known from Objective-C type encodings only says so under the image")
    func aClassKnownFromEncodingsOnlySaysSo() {
        let name = "map<NSView *, double, std::less<NSView *>, std::allocator<std::pair<NSView *const, double>>>"
        var declaration = Printer.ClassDeclaration(qualifiedName: name, imageName: "AppSupportUI")
        declaration.isKnownFromEncodingsOnly = true
        declaration.dataMembers = Self.dataMembers()
        let string = Printer(showsAddresses: true).interface(of: declaration)
        #expect(string.string == """
        // AppSupportUI
        // Known only from Objective-C type encodings: no symbol or run-time type information of the image names it, and an encoding records no namespace.
        class \(name) {
            // Data members (from Objective-C type encodings)
            struct CGRect frame;
            BOOL hidden;
        };
        """)
        #expect(Self.spans(of: .type(.class, .declaration), in: string) == [name])
    }

    @Test("a class claiming a union prints as a union")
    func aUnionRecordPrintsWithUnion() {
        var declaration = Printer.ClassDeclaration(qualifiedName: "Storage<int>", imageName: "AppSupportUI")
        declaration.isKnownFromEncodingsOnly = true
        declaration.isUnion = true
        declaration.dataMembers = Self.dataMembers()
        let string = Printer(showsAddresses: true).interface(of: declaration)
        #expect(string.string.contains("\nunion Storage<int> {\n    // Data members (from Objective-C type encodings)\n"))
        #expect(!string.string.contains("class"))
        #expect(Self.spans(of: .keyword, in: string).first == "union")
        // The name is still the class token that links to the object.
        #expect(Self.spans(of: .type(.class, .declaration), in: string) == ["Storage<int>"])
    }

    @Test("function names are function declarations, variable names member declarations")
    func declarationsCarryTheirSemanticTypes() {
        let string = Printer(showsAddresses: true).interface(of: Self.widget(
            functions: [.init(function: Self.draw, addresses: [])],
            variables: [.init(name: "count", addresses: [])]
        ))
        #expect(Self.spans(of: .function(.declaration), in: string) == ["draw"])
        #expect(Self.spans(of: .member(.declaration), in: string) == ["count"])
        #expect(Self.spans(of: .keyword, in: string).contains("const"))
    }

    @Test("an IOKit MetaClass declaration prints metaclass, size, and vtable without typeinfo")
    func ioKitMetaClassPrintsMetaclassAndSize() {
        var declaration = Printer.ClassDeclaration(
            qualifiedName: "IOSurfaceRoot",
            imageName: "com.apple.iokit.IOSurface",
            metadataOrigin: .ioKitMetaClass,
            instanceSize: 0x188,
            typeInfoAddress: "0xFFFFFE001000",
            virtualTableAddress: "0xFFFFFE002000"
        )
        declaration.bases = [.init(qualifiedName: "IOService", isVirtual: false, isPublic: true)]

        let withAddresses = Self.text(declaration, showsAddresses: true)
        #expect(withAddresses.contains("// com.apple.iokit.IOSurface · metaclass 0xFFFFFE001000 · size 0x188 · vtable 0xFFFFFE002000\n"))
        #expect(withAddresses.contains("// Recovered from IOKit OSMetaClass metadata.\n"))
        #expect(!withAddresses.contains("typeinfo"))

        let withoutAddresses = Self.text(declaration, showsAddresses: false)
        #expect(withoutAddresses.contains("// com.apple.iokit.IOSurface · size 0x188\n"))
        #expect(!withoutAddresses.contains("metaclass 0x"))
        #expect(!withoutAddresses.contains("vtable 0x"))
    }

    @Test("a class whose method names were matched against another kernel says so once")
    func inferredFunctionNamesAreNotedInTheHeader() {
        var declaration = Printer.ClassDeclaration(qualifiedName: "IOSurfaceRoot", imageName: "com.apple.iokit.IOSurface", metadataOrigin: .ioKitMetaClass)
        let note = "// Method names are inferred: the image has no symbols, and they were matched against a macOS kernel.\n"
        #expect(!Self.text(declaration, showsAddresses: true).contains("inferred"))
        declaration.hasInferredFunctionNames = true
        let text = Self.text(declaration, showsAddresses: true)
        #expect(text.components(separatedBy: note).count == 2)
        #expect(text.contains("// Recovered from IOKit OSMetaClass metadata.\n" + note))
    }

    @Test("a destructor only a base names is called after the class that prints it")
    func inheritedDestructorTakesTheClassName() throws {
        let baseDestructor = try #require(CPlusPlusSymbolName(mangledName: "__ZN8OSObjectD1Ev"))
        #expect(RuntimeCPlusPlusSection<RuntimeFileImageReading>.destructorName(replacing: baseDestructor, forClassNamed: "IOSurfaceRoot") == "~IOSurfaceRoot")
        #expect(RuntimeCPlusPlusSection<RuntimeFileImageReading>.destructorName(replacing: baseDestructor, forClassNamed: "OSPtr<OSObject>") == "~OSPtr")
        let method = try #require(CPlusPlusSymbolName(mangledName: "__ZN8OSObject4initEv"))
        #expect(RuntimeCPlusPlusSection<RuntimeFileImageReading>.destructorName(replacing: method, forClassNamed: "IOSurfaceRoot") == nil)
    }

    @Test("a virtual table symbol declaration prints vtable only without typeinfo or metaclass")
    func virtualTableSymbolDeclarationPrintsVtableOnly() {
        let declaration = Printer.ClassDeclaration(
            qualifiedName: "NonOSObjectHelper",
            imageName: "com.apple.kernel",
            metadataOrigin: .virtualTableSymbol,
            instanceSize: nil,
            typeInfoAddress: "0xFFFFFE003000",
            virtualTableAddress: "0xFFFFFE003000"
        )

        let text = Self.text(declaration, showsAddresses: true)
        #expect(text.contains("// com.apple.kernel · vtable 0xFFFFFE003000\n"))
        #expect(text.contains("// Recovered from virtual table symbol metadata.\n"))
        #expect(!text.contains("typeinfo"))
        #expect(!text.contains("metaclass"))
    }
}
