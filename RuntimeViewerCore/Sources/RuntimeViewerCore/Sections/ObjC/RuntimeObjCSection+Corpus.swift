import Foundation
import ObjCDeclarationRendering
import ObjCDump
import Semantic

extension RuntimeObjCSection {
    /// The object's corpus print: its interface marked for every combination
    /// of the Generation Options (`markedInterface(for:transformer:swiftImportNotes:resolutionSession:fieldNameIndex:)`)
    /// with the user's transformer, separated into the text and its
    /// visibility regions, plus its members. An Objective-C interface nests
    /// nothing, so no part of it belongs to another entry.
    ///
    /// The index keeps no member of any object, so the print parses the
    /// object now. `resolutionSession` is the corpus build's
    /// (`RuntimeEngine.InterfaceCorpusPrinting`): every print of the build
    /// shares it, so a superclass or protocol is parsed once for all of
    /// them, and it goes when the build does. A protocol's members are read
    /// through it before the print, which then finds the protocol there; the
    /// session keeps no class or category for its own sake, so those are
    /// parsed again for their members — a class's superclasses come out of
    /// the session then. The print is the same with or without a session.
    ///
    /// The Objective-C side keeps no interface cache, so there is nothing to
    /// bypass here: the builder is created per call. `nonisolated` because
    /// everything it reads is a `let` the section never changes, so a corpus
    /// build never holds the section while the content pane asks it for an
    /// interface, and prints of one image can overlap.
    ///
    /// `swiftImportNotes` are the ones the display passes for the object
    /// (`RuntimeEngine.objcSwiftImportNotes(for:)`): Find highlights a result
    /// at its place in this print, so the two must read alike.
    nonisolated func corpusPrint(for object: RuntimeObject, transformer: Transformer.Configuration, swiftImportNotes: ObjCSwiftImportNotes = ObjCSwiftImportNotes(), resolutionSession: ObjCResolutionSession? = nil) async throws -> RuntimeInterfaceCorpusPrint? {
        let name = object.withImagePath(imagePath)
        let protocolMembers: [RuntimeMemberDeclaration]?
        if case .objc(.type(.protocol)) = name.kind {
            protocolMembers = objcIndexer.protocolInfo(forName: name.name, in: resolutionSession).map(Self.memberDeclarations(of:)) ?? []
        } else {
            protocolMembers = nil
        }
        // A struct or union reads with the engine's harvested field names,
        // as the content pane shows it; nothing else waits for the harvest.
        let fieldNameIndex: ObjCFieldNameIndex
        if case .c = name.kind {
            fieldNameIndex = await factory.fieldNameIndex()
        } else {
            fieldNameIndex = ObjCFieldNameIndex()
        }
        guard let markedInterface = markedInterface(for: object, transformer: transformer.objc, swiftImportNotes: swiftImportNotes, resolutionSession: resolutionSession, fieldNameIndex: fieldNameIndex) else {
            throw Error.invalidRuntimeObject
        }
        let separated = markedInterface.frozen().separatingVisibilityRegions()
        return RuntimeInterfaceCorpusPrint(
            object: object,
            interface: separated.text,
            visibilityRegions: separated.regions,
            members: protocolMembers ?? memberDeclarations(for: object, resolutionSession: resolutionSession),
            nestedDefinitionRanges: []
        )
    }

    /// The object's members as `ObjCClassInfo` / `ObjCProtocolInfo` /
    /// `ObjCCategoryInfo` list them, not yet located in any text, parsed now.
    /// C structs and unions have no members in this sense. Parsing a class
    /// walks its superclasses as well, which `resolutionSession` keeps.
    nonisolated func memberDeclarations(for object: RuntimeObject, resolutionSession: ObjCResolutionSession? = nil) -> [RuntimeMemberDeclaration] {
        let name = object.withImagePath(imagePath)
        switch name.kind {
        case .objc(.type(.class)):
            guard let classInfo = objcIndexer.classInfoChain(forName: name.name, in: resolutionSession)?.first else { return [] }
            return Self.memberDeclarations(
                properties: classInfo.properties,
                classProperties: classInfo.classProperties,
                methods: classInfo.methods,
                classMethods: classInfo.classMethods,
                instanceVariables: classInfo.ivars
            )
        case .objc(.type(.protocol)):
            guard let protocolInfo = objcIndexer.protocolInfo(forName: name.name, in: resolutionSession) else { return [] }
            return Self.memberDeclarations(of: protocolInfo)
        case .objc(.category(.class)):
            guard let categoryInfo = objcIndexer.categoryInfo(forName: name.name, in: resolutionSession) else { return [] }
            return Self.memberDeclarations(
                properties: categoryInfo.properties,
                classProperties: categoryInfo.classProperties,
                methods: categoryInfo.methods,
                classMethods: categoryInfo.classMethods,
                instanceVariables: []
            )
        default:
            return []
        }
    }

    private static func memberDeclarations(of protocolInfo: ObjCProtocolInfo) -> [RuntimeMemberDeclaration] {
        memberDeclarations(
            properties: protocolInfo.properties + protocolInfo.optionalProperties,
            classProperties: protocolInfo.classProperties + protocolInfo.optionalClassProperties,
            methods: protocolInfo.methods + protocolInfo.optionalMethods,
            classMethods: protocolInfo.classMethods + protocolInfo.optionalClassMethods,
            instanceVariables: []
        )
    }

    private static func memberDeclarations(
        properties: [ObjCPropertyInfo],
        classProperties: [ObjCPropertyInfo],
        methods: [ObjCMethodInfo],
        classMethods: [ObjCMethodInfo],
        instanceVariables: [ObjCIvarInfo]
    ) -> [RuntimeMemberDeclaration] {
        var members: [RuntimeMemberDeclaration] = []
        for property in properties {
            members.append(RuntimeMemberDeclaration(name: property.name, kind: .objcProperty, isStatic: false, declarationText: property.name, lineNumber: nil))
        }
        for property in classProperties {
            members.append(RuntimeMemberDeclaration(name: property.name, kind: .objcProperty, isStatic: true, declarationText: property.name, lineNumber: nil))
        }
        for instanceVariable in instanceVariables {
            members.append(RuntimeMemberDeclaration(name: instanceVariable.name, kind: .objcIvar, isStatic: false, declarationText: instanceVariable.name, lineNumber: nil))
        }
        for method in classMethods {
            members.append(RuntimeMemberDeclaration(name: method.name, kind: .objcMethod, isStatic: true, declarationText: method.name, lineNumber: nil))
        }
        for method in methods {
            members.append(RuntimeMemberDeclaration(name: method.name, kind: .objcMethod, isStatic: false, declarationText: method.name, lineNumber: nil))
        }
        return members
    }
}
