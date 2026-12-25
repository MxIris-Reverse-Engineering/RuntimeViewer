import Foundation
import FoundationToolbox
import MachOKit
import MachOKitExtensions
import MachODependencies
import CPlusPlusSymbols
import Semantic
#if MachOKernelCache
import MachOKernelCache
#endif

/// An image's C++ classes and namespaces, read through MachOKitExtensions:
/// the scope tree `CPlusPlusSymbolIndexStore` sorts the image's C++ symbols
/// into, and the classes `CPlusPlusClassIndexStore` reads from its run-time
/// type information and vtables, which find a class whose symbols are
/// stripped too.
///
/// The two stores keep each image's index in a cache of their own; this
/// section keeps only the objects made from them and the names it looks
/// classes up by, and asks the stores again for members and vtables when an
/// interface is printed. `RuntimeCPlusPlusSectionFactory.removeAllSections()`
/// drops the stores' indexes of the images it built sections for.
@Loggable(.private)
actor RuntimeCPlusPlusSection<Reading: RuntimeImageReading>: RuntimeCPlusPlusSectioning {
    typealias MachO = Reading.MachO

    enum Error: Swift.Error {
        case invalidRuntimeObject
    }

    nonisolated let imagePath: String

    private let machO: MachO

    /// Where the bases of a standalone file's classes are looked for when a
    /// slot is named through them; `nil` for an image of a process or of a
    /// dyld shared cache, whose other images the stores find themselves.
    private let dependencySearchPaths: [DependencySearchPath]?

    /// The tree; the records of the image's Objective-C type encodings it
    /// lists as classes of their own are added once they are claimed
    /// (``adoptEncodedRecords(_:)``).
    private var objects: [RuntimeObject]

    /// Every object of the tree, nested ones included, by name.
    private var objectsByName: [String: RuntimeObject]

    /// Where the image's encoded records went; `nil` until they are claimed.
    private var encodedRecordClaim: CPlusPlusEncodedRecordClaim?

    /// The class each claimed record went to, by record.
    private var classNamesByClaimedRecord: [RuntimeObjCEncodedRecord: String] = [:]

    /// The tree's classes by the comparable form of their last name
    /// component, before any record is claimed: what
    /// ``uniqueClass(withComponent:)`` asks until then. Made when first asked.
    private var unclaimedClassLookup: CPlusPlusEncodedRecordClaim?

    /// The classes run-time type information shows, by qualified name.
    private let classesByName: [String: CPlusPlusClass]

    /// The mangled type name of every base of the image's classes, by the
    /// base's qualified name.
    private let mangledTypeNamesByBaseName: [String: String]

    /// The resolved defining image path or bundle identifier of bases in
    /// other images, by the base's qualified name.
    private let baseInstallNamesByName: [String: String]

    /// `imagePath` is the key the factory caches the section under.
    /// `dependencySearchPaths` are the catalog's for the image; they are used
    /// only when `machO` is a standalone file.
    init(imagePath: String, machO: MachO, dependencySearchPaths: [DependencySearchPath], progressContinuation: LoadingEventContinuation? = nil) {
        #log(.info, "Initializing C++ section for image: \(imagePath, privacy: .public)")
        self.imagePath = imagePath
        self.machO = machO
        if let file = machO as? MachOFile, file.cache == nil {
            self.dependencySearchPaths = dependencySearchPaths
        } else {
            self.dependencySearchPaths = nil
        }

        let symbolStore = CPlusPlusSymbolIndexStore.shared
        let classStore = CPlusPlusClassIndexStore.shared
        Self.report(.indexingCPlusPlusSymbols, currentCount: 0, to: progressContinuation)
        symbolStore.prepare(in: machO)
        Self.report(.indexingCPlusPlusSymbols, currentCount: 1, to: progressContinuation)
        Self.report(.indexingCPlusPlusClasses, currentCount: 0, to: progressContinuation)
        let classes = classStore.classes(in: machO)
        Self.report(.indexingCPlusPlusClasses, currentCount: 1, to: progressContinuation)

        var classesByName: [String: CPlusPlusClass] = [:]
        var mangledTypeNamesByBaseName: [String: String] = [:]
        var baseInstallNamesByName: [String: String] = [:]
        // `classes(in:)` is ascending by name, then typeinfo offset: the
        // first of several hidden classes sharing a name is the one
        // `class(named:in:)` answers with.
        for polymorphicClass in classes where classesByName[polymorphicClass.qualifiedName] == nil {
            classesByName[polymorphicClass.qualifiedName] = polymorphicClass
            for base in polymorphicClass.bases {
                if mangledTypeNamesByBaseName[base.qualifiedName] == nil {
                    mangledTypeNamesByBaseName[base.qualifiedName] = base.mangledTypeName
                }
                if case .otherImage(let installName) = base.location,
                   let installName,
                   !installName.isEmpty,
                   baseInstallNamesByName[base.qualifiedName] == nil {
                    baseInstallNamesByName[base.qualifiedName] = installName
                }
            }
        }
        self.classesByName = classesByName
        self.mangledTypeNamesByBaseName = mangledTypeNamesByBaseName
        self.baseInstallNamesByName = baseInstallNamesByName

        let objects = CPlusPlusObjectTreeBuilder(imagePath: imagePath).objects(
            globalScope: Self.treeScope(of: .global, in: machO),
            classes: classes.map { CPlusPlusObjectTreeBuilder.ClassName(path: $0.scopePath, baseName: $0.baseName) }
        )
        self.objects = objects
        let objectsByName = Self.objectsByName(in: objects)
        self.objectsByName = objectsByName
        #log(.info, "C++ section for \(imagePath, privacy: .public): \(classes.count, privacy: .public) classes with run-time type information, \(objectsByName.count, privacy: .public) objects")
    }

    /// Every object below `objects`, nested ones included, by name.
    private static func objectsByName(in objects: [RuntimeObject]) -> [String: RuntimeObject] {
        var objectsByName: [String: RuntimeObject] = [:]
        func register(_ object: RuntimeObject) {
            objectsByName[object.name] = object
            object.children.forEach(register)
        }
        objects.forEach(register)
        return objectsByName
    }

    private static func report(_ phase: RuntimeObjectsLoadingProgress.Phase, currentCount: Int, to continuation: LoadingEventContinuation?) {
        continuation?.yield(.progress(RuntimeObjectsLoadingProgress(phase: phase, itemDescription: "", currentCount: currentCount, totalCount: 1)))
    }

    /// `scope` and everything below it, as the tree builder takes it.
    private static func treeScope(of scope: CPlusPlusScope, in machO: MachO) -> CPlusPlusObjectTreeBuilder.Scope {
        let store = CPlusPlusSymbolIndexStore.shared
        let kind: CPlusPlusObjectTreeBuilder.Scope.Kind = switch scope.kind {
        case .type: .type
        case .function: .function
        case .namespace: .namespace
        default: .undetermined
        }
        // A function scope is dropped with all of it, so nothing below it is read.
        let children = kind == .function ? [] : store.childScopes(of: scope, in: machO).map { treeScope(of: $0, in: machO) }
        return CPlusPlusObjectTreeBuilder.Scope(
            path: scope.path,
            baseName: scope.baseName,
            kind: kind,
            hasMembers: { store.members(of: scope, in: machO).contains(where: isPrinted) },
            children: children
        )
    }

    /// Whether a namespace's interface prints `member`: a function, a
    /// constructor or destructor, or a variable, without a suffix such as
    /// `.cold.1`. A scope holding nothing else — a block's invocation, a
    /// guard variable, a thunk — has nothing to show, and is no object when it
    /// is a namespace.
    static func isPrinted(_ member: CPlusPlusSymbol) -> Bool {
        guard member.name.suffix == nil else { return false }
        switch member.name.kind {
        case .function, .constructor, .destructor, .variable:
            return true
        default:
            return false
        }
    }

    // MARK: - Objects

    func allObjects() -> [RuntimeObject] {
        objects
    }

    func object(named qualifiedName: String) -> RuntimeObject? {
        objectsByName[qualifiedName]
    }

    func mangledTypeName(ofBaseNamed qualifiedName: String) -> String? {
        mangledTypeNamesByBaseName[qualifiedName]
    }

    func definingImagePath(ofBaseNamed qualifiedName: String) -> String? {
        baseInstallNamesByName[qualifiedName]
    }

    func primaryBase(ofClassNamed qualifiedName: String) -> RuntimeCPlusPlusBaseReference? {
        guard let polymorphicClass = classesByName[qualifiedName],
              let base = polymorphicClass.bases.first(where: { !$0.isVirtual && $0.offset == 0 }) else { return nil }
        let isInSameImage: Bool
        let installName: String?
        switch base.location {
        case .sameImage:
            isInSameImage = true
            installName = nil
        case .otherImage(let resolvedInstallName):
            isInSameImage = false
            installName = resolvedInstallName
        }
        return RuntimeCPlusPlusBaseReference(
            qualifiedName: base.qualifiedName,
            mangledTypeName: base.mangledTypeName,
            isInSameImage: isInSameImage,
            installName: installName
        )
    }

    func derivedClasses(of object: RuntimeObject) -> [RuntimeObject] {
        guard let polymorphicClass = classesByName[object.name] else { return [] }
        return CPlusPlusClassIndexStore.shared.derivedClasses(of: polymorphicClass, in: machO).compactMap { objectsByName[$0.qualifiedName] }
    }

    func externalDirectDerivedClasses(ofClassNamed qualifiedName: String) -> [RuntimeCPlusPlusExternalDerivedClass] {
        var result: [RuntimeCPlusPlusExternalDerivedClass] = []
        for polymorphicClass in classesByName.values {
            guard let object = objectsByName[polymorphicClass.qualifiedName] else { continue }
            var matched = false
            var matchedInstallName: String?
            for base in polymorphicClass.bases where base.qualifiedName == qualifiedName {
                guard case .otherImage(let installName) = base.location else { continue }
                matched = true
                if let installName, !installName.isEmpty {
                    matchedInstallName = installName
                    break
                }
            }
            if matched {
                result.append(RuntimeCPlusPlusExternalDerivedClass(object: object, baseInstallName: matchedInstallName))
            }
        }
        return result.sorted { $0.object.name < $1.object.name }
    }

    func memberAddresses(for object: RuntimeObject, memberName: String?) -> [RuntimeMemberAddress] {
        guard let listedObject = objectsByName[object.name] else { return [] }
        let normalizedFilter = memberName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matchesFilter: (String, String) -> Bool = { printedName, symbolName in
            guard let normalizedFilter, !normalizedFilter.isEmpty else { return true }
            return printedName.lowercased().contains(normalizedFilter)
                || symbolName.lowercased().contains(normalizedFilter)
        }

        var results: [RuntimeMemberAddress] = []
        var seenKeySet: Set<String> = []

        func appendIfNew(name: String, kind: String, symbolName: String, address: String) {
            guard matchesFilter(name, symbolName) else { return }
            let dedupeKey = "\(name)\u{0}\(address)"
            guard seenKeySet.insert(dedupeKey).inserted else { return }
            results.append(RuntimeMemberAddress(name: name, kind: kind, symbolName: symbolName, address: address))
        }

        switch listedObject.kind {
        case .cPlusPlus(.class):
            if let polymorphicClass = classesByName[listedObject.name] {
                for table in virtualTables(of: polymorphicClass) {
                    for virtualFunction in table.functions {
                        let resolvedAddress: String? = switch virtualFunction.implementation {
                        case .function(let offset):
                            address(forOffset: offset)
                        case .otherImage(let otherAddress):
                            "0x" + String(otherAddress, radix: 16, uppercase: true)
                        case .imported, .pureVirtual, .deletedVirtual:
                            nil
                        }
                        guard let resolvedAddress else { continue }
                        let printedName = virtualFunction.name.map { name in
                            Self.inheritedDestructorName(for: virtualFunction, of: polymorphicClass).map { $0 + (name.parameters ?? "") }
                                ?? Self.printedMemberName(of: name)
                        } ?? "slot_\(virtualFunction.slotIndex)"
                        let symbolName = virtualFunction.name?.mangledName ?? ""
                        let kind = virtualFunction.baseFunction?.isInherited == true ? "vtable.inherited" : "vtable"
                        appendIfNew(name: printedName, kind: kind, symbolName: symbolName, address: resolvedAddress)
                    }
                }
            }
            if let scope = CPlusPlusSymbolIndexStore.shared.scope(named: listedObject.name, in: machO) {
                for member in CPlusPlusSymbolIndexStore.shared.members(of: scope, in: machO) where member.name.suffix == nil {
                    guard let kind = Self.memberAddressKind(of: member.name.kind) else { continue }
                    appendIfNew(
                        name: Self.printedMemberName(of: member.name),
                        kind: kind,
                        symbolName: member.symbol.name,
                        address: address(forOffset: member.offset)
                    )
                }
            }
        case .cPlusPlus(.namespace):
            let isGlobal = listedObject.name == CPlusPlusObjectTreeBuilder.globalNamespaceName
            let scope = isGlobal ? CPlusPlusScope.global : CPlusPlusSymbolIndexStore.shared.scope(named: listedObject.name, in: machO)
            if let scope {
                for member in CPlusPlusSymbolIndexStore.shared.members(of: scope, in: machO) where member.name.suffix == nil {
                    guard let kind = Self.memberAddressKind(of: member.name.kind) else { continue }
                    appendIfNew(
                        name: Self.printedMemberName(of: member.name),
                        kind: kind,
                        symbolName: member.symbol.name,
                        address: address(forOffset: member.offset)
                    )
                }
            }
        default:
            break
        }
        return results
    }

    private static func memberAddressKind(of kind: CPlusPlusSymbolName.Kind) -> String? {
        switch kind {
        case .constructor: "ctor"
        case .destructor: "dtor"
        case .function: "func"
        case .variable: "var"
        default: nil
        }
    }

    private static func printedMemberName(of symbolName: CPlusPlusSymbolName) -> String {
        let base = symbolName.baseName + (symbolName.templateArguments ?? "")
        if let parameters = symbolName.parameters {
            return base + parameters
        }
        return base
    }

    // MARK: - Records of Objective-C type encodings

    var hasAdoptedEncodedRecords: Bool {
        encodedRecordClaim != nil
    }

    func adoptEncodedRecords(_ records: [RuntimeObjCEncodedRecord]) {
        guard encodedRecordClaim == nil else { return }
        let claim = CPlusPlusEncodedRecordClaim(records: records, objects: objects, imagePath: imagePath)
        encodedRecordClaim = claim
        unclaimedClassLookup = nil
        classNamesByClaimedRecord = Dictionary(claim.recordsByClassName.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        if !claim.standaloneClassNames.isEmpty {
            objects = claim.objects
            objectsByName = Self.objectsByName(in: claim.objects)
        }
        #log(.info, "C++ section for \(self.imagePath, privacy: .public) claimed \(claim.claimedRecords.count, privacy: .public) of \(records.count, privacy: .public) encoded records, \(claim.standaloneClassNames.count, privacy: .public) as classes of their own")
    }

    func claimedRecords() -> Set<RuntimeObjCEncodedRecord> {
        encodedRecordClaim?.claimedRecords ?? []
    }

    func encodedRecord(ofClassNamed qualifiedName: String) -> RuntimeObjCEncodedRecord? {
        encodedRecordClaim?.recordsByClassName[qualifiedName]
    }

    func object(claiming record: RuntimeObjCEncodedRecord) -> RuntimeObject? {
        classNamesByClaimedRecord[record].flatMap { objectsByName[$0] }
    }

    func uniqueClass(withComponent component: String) -> RuntimeObject? {
        let claim: CPlusPlusEncodedRecordClaim
        if let encodedRecordClaim {
            claim = encodedRecordClaim
        } else if let unclaimedClassLookup {
            claim = unclaimedClassLookup
        } else {
            claim = CPlusPlusEncodedRecordClaim(records: [], objects: objects, imagePath: imagePath)
            unclaimedClassLookup = claim
        }
        return claim.uniqueClassName(withComponent: component).flatMap { objectsByName[$0] }
    }

    // MARK: - Interfaces

    func interface(for object: RuntimeObject, options: RuntimeObjectInterface.GenerationOptions, dataMembers: SemanticString?) throws -> RuntimeObjectInterface {
        guard let listedObject = objectsByName[object.name] else {
            #log(.default, "No C++ object named \(object.name, privacy: .public) in \(self.imagePath, privacy: .public)")
            throw Error.invalidRuntimeObject
        }
        let printer = CPlusPlusInterfacePrinter(showsAddresses: options.objcHeaderOptions.addMethodIMPAddressComments)
        let interfaceString: SemanticString = switch listedObject.kind {
        case .cPlusPlus(.class):
            printer.interface(of: classDeclaration(of: listedObject, dataMembers: dataMembers))
        case .cPlusPlus(.classTemplate):
            printer.interface(of: classTemplateDeclaration(of: listedObject))
        default:
            printer.interface(of: namespaceDeclaration(of: listedObject))
        }
        return RuntimeObjectInterface(object: listedObject, interfaceString: interfaceString, interfaceLanguage: .cPlusPlus)
    }

    private var imageName: String {
        imagePath.runtimeImageDisplayName
    }

    private func address(forOffset offset: Int) -> String {
        "0x" + machO.addressString(forOffset: offset)
    }

    private func classDeclaration(of object: RuntimeObject, dataMembers: SemanticString?) -> CPlusPlusInterfacePrinter.ClassDeclaration {
        var declaration = CPlusPlusInterfacePrinter.ClassDeclaration(qualifiedName: object.name, imageName: imageName)
        declaration.dataMembers = dataMembers
        if let encodedRecordClaim, let record = encodedRecordClaim.recordsByClassName[object.name] {
            declaration.isKnownFromEncodingsOnly = encodedRecordClaim.standaloneClassNames.contains(object.name)
            declaration.isUnion = record.kind == .union
        }
        var virtualFunctions: Set<CPlusPlusInterfacePrinter.Function> = []
        if let polymorphicClass = classesByName[object.name] {
            let tables = virtualTables(of: polymorphicClass)
            declaration.typeInfoAddress = address(forOffset: polymorphicClass.typeInfoOffset)
            declaration.virtualTableAddress = tables.first(where: \.isPrimary).map { address(forOffset: $0.addressPointOffset) }
            #if MachOKernelCache
            switch polymorphicClass.metadataKind {
            case .runtimeTypeInformation:
                declaration.metadataOrigin = .itaniumRTTI
            case .ioKitMetaClass:
                declaration.metadataOrigin = .ioKitMetaClass
            case .virtualTableSymbol:
                declaration.metadataOrigin = .virtualTableSymbol
            default:
                declaration.metadataOrigin = .itaniumRTTI
            }
            declaration.instanceSize = polymorphicClass.instanceSize
            declaration.isRecoveredFromTypeInfoOnly = declaration.metadataOrigin == .itaniumRTTI && !polymorphicClass.hasTypeInfoSymbol
            #else
            declaration.metadataOrigin = .itaniumRTTI
            declaration.instanceSize = nil
            declaration.isRecoveredFromTypeInfoOnly = !polymorphicClass.hasTypeInfoSymbol
            #endif
            declaration.hasNonUniqueTypeInfo = !polymorphicClass.hasUniqueTypeInfo
            declaration.bases = polymorphicClass.bases.map { .init(qualifiedName: $0.qualifiedName, isVirtual: $0.isVirtual, isPublic: $0.isPublic) }
            declaration.tables = tables.map { table in
                CPlusPlusInterfacePrinter.Table(
                    offsetToTop: table.offsetToTop,
                    subobjectClassName: table.subobjectClassName,
                    slots: table.functions.map { slot(of: $0, in: polymorphicClass) }
                )
            }
            declaration.hasInferredFunctionNames = tables.contains { $0.functions.contains(where: \.isNameInferred) }
            for table in tables {
                for function in table.functions {
                    if case .function = function.implementation, let name = function.symbolName {
                        virtualFunctions.insert(Self.function(of: name))
                    }
                }
            }
        }
        if let scope = CPlusPlusSymbolIndexStore.shared.scope(named: object.name, in: machO) {
            var constructorsAndDestructors = MemberCollector()
            var memberFunctions = MemberCollector()
            var variables = MemberCollector()
            for member in CPlusPlusSymbolIndexStore.shared.members(of: scope, in: machO) where member.name.suffix == nil {
                let function = Self.function(of: member.name)
                switch member.name.kind {
                case .constructor, .destructor:
                    guard !virtualFunctions.contains(function) else { continue }
                    constructorsAndDestructors.add(function, address: address(forOffset: member.offset))
                case .function:
                    guard !virtualFunctions.contains(function) else { continue }
                    memberFunctions.add(function, address: address(forOffset: member.offset))
                case .variable:
                    variables.add(Self.variableFunction(of: member.name), address: address(forOffset: member.offset))
                default:
                    continue
                }
            }
            declaration.constructorsAndDestructors = constructorsAndDestructors.members
            declaration.memberFunctions = memberFunctions.members
            declaration.variables = variables.members.map { .init(name: $0.function.name, addresses: $0.addresses) }
        }
        declaration.declaredTypes = Self.declared(in: object)
        return declaration
    }

    private func classTemplateDeclaration(of object: RuntimeObject) -> CPlusPlusInterfacePrinter.ClassTemplateDeclaration {
        CPlusPlusInterfacePrinter.ClassTemplateDeclaration(
            qualifiedName: object.name,
            imageName: imageName,
            specializations: object.children.map(Self.declaration(of:))
        )
    }

    /// What an interface lists as declared in `object`: its children, each
    /// class template node replaced by the specializations it gathers and in
    /// the order they took before there were template nodes, so that the text
    /// names every specialization in full, as it always did.
    private static func declared(in object: RuntimeObject) -> [CPlusPlusInterfacePrinter.Declared] {
        object.children.openingCPlusPlusClassTemplateNodes.map(declaration(of:))
    }

    private static func declaration(of object: RuntimeObject) -> CPlusPlusInterfacePrinter.Declared {
        .init(qualifiedName: object.name, isClass: object.kind == .cPlusPlus(.class))
    }

    private func namespaceDeclaration(of object: RuntimeObject) -> CPlusPlusInterfacePrinter.NamespaceDeclaration {
        let isGlobal = object.name == CPlusPlusObjectTreeBuilder.globalNamespaceName
        var declaration = CPlusPlusInterfacePrinter.NamespaceDeclaration(qualifiedName: object.name, imageName: imageName, isGlobal: isGlobal)
        let scope = isGlobal ? CPlusPlusScope.global : CPlusPlusSymbolIndexStore.shared.scope(named: object.name, in: machO)
        if let scope {
            declaration.isUndetermined = scope.kind == .undetermined
            var functions = MemberCollector()
            var variables = MemberCollector()
            for member in CPlusPlusSymbolIndexStore.shared.members(of: scope, in: machO) where member.name.suffix == nil {
                switch member.name.kind {
                case .function, .constructor, .destructor:
                    functions.add(Self.function(of: member.name), address: address(forOffset: member.offset))
                case .variable:
                    variables.add(Self.variableFunction(of: member.name), address: address(forOffset: member.offset))
                default:
                    continue
                }
            }
            declaration.functions = functions.members
            declaration.variables = variables.members.map { .init(name: $0.function.name, addresses: $0.addresses) }
        }
        declaration.declared = Self.declared(in: object)
        return declaration
    }

    private func virtualTables(of polymorphicClass: CPlusPlusClass) -> [CPlusPlusVirtualTable] {
        if let dependencySearchPaths, let file = machO as? MachOFile {
            return CPlusPlusClassIndexStore.shared.virtualTables(of: polymorphicClass, in: file, dependencySearchPaths: dependencySearchPaths)
        }
        return CPlusPlusClassIndexStore.shared.virtualTables(of: polymorphicClass, in: machO)
    }

    private func slot(of function: CPlusPlusVirtualFunction, in polymorphicClass: CPlusPlusClass) -> CPlusPlusInterfacePrinter.Slot {
        let implementation: CPlusPlusInterfacePrinter.Slot.Implementation = switch function.implementation {
        case .function(let offset): .address(address(forOffset: offset))
        case .imported(_, let installName): .imported(installName: installName)
        case .otherImage(let otherAddress): .otherImage(address: "0x" + String(otherAddress, radix: 16, uppercase: true))
        case .pureVirtual: .pureVirtual
        case .deletedVirtual: .deletedVirtual
        }
        let relation: CPlusPlusInterfacePrinter.Slot.Relation? = function.baseFunction.map { baseFunction in
            baseFunction.isInherited ? .inherited(baseFunction.className) : .overrides(baseFunction.className)
        }
        var printedFunction = function.name.map(Self.function(of:))
        if let destructorName = Self.inheritedDestructorName(for: function, of: polymorphicClass) {
            printedFunction?.name = destructorName
        }
        return CPlusPlusInterfacePrinter.Slot(
            index: function.slotIndex,
            function: printedFunction,
            implementation: implementation,
            relation: relation
        )
    }

    // MARK: - Names

    /// What a destructor slot is called when only a base names it: every class
    /// has a destructor of its own, so the name is the class's, not the
    /// base's. `nil` for any other function, and for a destructor the slot's
    /// own implementation has a symbol for.
    private static func inheritedDestructorName(for function: CPlusPlusVirtualFunction, of polymorphicClass: CPlusPlusClass) -> String? {
        guard function.symbolName == nil, let name = function.name else { return nil }
        return destructorName(replacing: name, forClassNamed: polymorphicClass.baseName)
    }

    /// `~<class>` when `name` is a destructor's, `nil` when it is not. A class
    /// template specialization's destructor leaves out the arguments.
    static func destructorName(replacing name: CPlusPlusSymbolName, forClassNamed classBaseName: String) -> String? {
        guard name.kind == .destructor else { return nil }
        return "~" + classBaseName.prefix { $0 != "<" }
    }

    static func function(of name: CPlusPlusSymbolName) -> CPlusPlusInterfacePrinter.Function {
        var qualifiers: [String] = []
        if name.functionQualifiers.contains(.const) { qualifiers.append("const") }
        if name.functionQualifiers.contains(.volatile) { qualifiers.append("volatile") }
        if name.functionQualifiers.contains(.restrict) { qualifiers.append("restrict") }
        if name.functionQualifiers.contains(.lValueReference) { qualifiers.append("&") }
        if name.functionQualifiers.contains(.rValueReference) { qualifiers.append("&&") }
        return CPlusPlusInterfacePrinter.Function(
            returnType: name.returnType,
            returnTypeRanges: name.returnTypeReferences.map(\.range),
            name: name.baseName + (name.templateArguments ?? ""),
            parameters: name.parameters ?? "()",
            parameterTypeRanges: name.parameters == nil ? [] : name.parameterTypeReferences.map(\.range),
            qualifiers: qualifiers
        )
    }

    /// A variable's name, carried in a `Function` without parameters so
    /// variables share `MemberCollector` with functions.
    private static func variableFunction(of name: CPlusPlusSymbolName) -> CPlusPlusInterfacePrinter.Function {
        CPlusPlusInterfacePrinter.Function(name: name.baseName + (name.templateArguments ?? ""), parameters: nil)
    }
}

/// The members of a scope by declaration, in the order first met, each with
/// the addresses of every symbol that declares it — the variants of a
/// constructor or a destructor print one declaration.
private struct MemberCollector {
    private(set) var members: [CPlusPlusInterfacePrinter.Member] = []
    private var indicesByFunction: [CPlusPlusInterfacePrinter.Function: Int] = [:]

    mutating func add(_ function: CPlusPlusInterfacePrinter.Function, address: String) {
        if let index = indicesByFunction[function] {
            if !members[index].addresses.contains(address) {
                members[index].addresses.append(address)
            }
        } else {
            indicesByFunction[function] = members.count
            members.append(.init(function: function, addresses: [address]))
        }
    }
}
