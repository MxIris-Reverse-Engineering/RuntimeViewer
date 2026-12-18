import Foundation
import Semantic

/// How the engine hands the structs and unions of an image's Objective-C type
/// encodings to the image's C++ section, and what the C list leaves out once
/// it has (proposal `cplusplus-records-from-objc-encodings`).
///
/// The claim happens the first time the engine holds both sections of an
/// image, and only then: a C++ section built for a base lookup in another
/// image waits until its own image is listed, because building the
/// Objective-C section for it would index an image the user never opened.
/// Only a request that lists C++ objects sees the claim; every other
/// requester keeps getting every record in the C list. A C++ page claims
/// first too, building its image's Objective-C section if it has none, and
/// prints the data members of the record its class claimed. So does a
/// request for a C struct or union that asks to be answered with C++
/// objects, building the image's C++ section if the Objective-C section that
/// printed the record is there; and a C++ name no C++ section knows falls
/// back to what it means on an Objective-C page. Both pages are the ones a
/// user opened, and each is built the same whether or not the image was
/// listed first, so a page the app caches never goes stale.
extension RuntimeEngine {
    /// Hands the image's encoded records to its C++ section the first time
    /// the engine has both sections of the image. Builds neither section.
    func adoptEncodedRecordsIfPossible(forImageAt imagePath: String) async {
        let imagePath = imageCatalog.canonicalImagePath(imagePath)
        guard let cPlusPlusSection = await cPlusPlusSectionFactory.existingSection(for: imagePath),
              await !cPlusPlusSection.hasAdoptedEncodedRecords,
              let objcSection = await objcSectionFactory.existingSection(for: imagePath)
        else { return }
        await cPlusPlusSection.adoptEncodedRecords(objcSection.encodedRecords())
    }

    /// `objcObjects` without the structs and unions the image's C++ section
    /// claimed; `objcObjects` as they are while it has claimed none.
    func removingClaimedRecords(from objcObjects: [RuntimeObject], inImageAt imagePath: String) async -> [RuntimeObject] {
        let imagePath = imageCatalog.canonicalImagePath(imagePath)
        guard let cPlusPlusSection = await cPlusPlusSectionFactory.existingSection(for: imagePath) else { return objcObjects }
        let claimedRecords = await cPlusPlusSection.claimedRecords()
        guard !claimedRecords.isEmpty else { return objcObjects }
        let claimedNamesByKind = Dictionary(grouping: claimedRecords, by: \.cObjectKind).mapValues { Set($0.map(\.name)) }
        return objcObjects.filter { object in
            guard let claimedNames = claimedNamesByKind[object.kind] else { return true }
            return !claimedNames.contains(object.name)
        }
    }

    /// `object` as `cPlusPlusSection` prints it, after the section has claimed
    /// its image's encoded records, with the data members of the record its
    /// class claimed.
    ///
    /// Builds the image's Objective-C section when it has none, as a link to
    /// an Objective-C class builds the section of the image defining it: the
    /// page is one the user opened — a base class in another image, a bookmark
    /// in a new session — and it has to read as it will once the image is
    /// listed, or the app's interface cache would keep a page without data
    /// members.
    func cPlusPlusInterface(of object: RuntimeObject, in cPlusPlusSection: any RuntimeCPlusPlusSectioning, options: RuntimeObjectInterface.GenerationOptions) async throws -> RuntimeObjectInterface {
        _ = try? await objcSectionFactory.section(for: cPlusPlusSection.imagePath)
        await adoptEncodedRecordsIfPossible(forImageAt: cPlusPlusSection.imagePath)
        let dataMembers = await dataMembers(ofClassNamed: object.name, in: cPlusPlusSection, options: options)
        return try await cPlusPlusSection.interface(for: object, options: options, dataMembers: dataMembers)
    }

    /// The C++ object answering a request for the C struct or union `object`,
    /// after the image's C++ section has claimed its encoded records if it
    /// can: the class that claimed the record, or — when the image's
    /// Objective-C section has no record of that name, as for a struct the
    /// encodings only point to — the one class of the C++ section whose last
    /// name component is the record's name. `nil` for anything else.
    ///
    /// While the image has its Objective-C section — the one that prints the
    /// C record — the C++ section is built for the claim if it is not there
    /// yet, so the request is answered the same before the image's C++ objects
    /// are listed as after. Without the Objective-C section nothing is built:
    /// only a C++ section that exists answers, and the C page answers when
    /// none does — the app indexes the image and asks again.
    func cPlusPlusObject(answering object: RuntimeObject) async -> RuntimeObject? {
        guard object.kind == .c(.struct) || object.kind == .c(.union) else { return nil }
        let imagePath = imageCatalog.canonicalImagePath(object.imagePath)
        let objcSection = await objcSectionFactory.existingSection(for: imagePath)
        let cPlusPlusSection = if objcSection != nil {
            try? await cPlusPlusSectionFactory.section(for: imagePath).section
        } else {
            await cPlusPlusSectionFactory.existingSection(for: imagePath)
        }
        guard let cPlusPlusSection else { return nil }
        await adoptEncodedRecordsIfPossible(forImageAt: imagePath)
        let isRequestedRecord: (RuntimeObjCEncodedRecord) -> Bool = { $0.name == object.name && $0.cObjectKind == object.kind }
        if let claimedRecord = await cPlusPlusSection.claimedRecords().first(where: isRequestedRecord) {
            return await cPlusPlusSection.object(claiming: claimedRecord)
        }
        guard objcSection?.encodedRecords().contains(where: isRequestedRecord) != true else { return nil }
        return await cPlusPlusSection.uniqueClass(withComponent: object.name)
    }

    /// What a C++ name no C++ section knows stands for when it came from an
    /// Objective-C renderer: the data members of a C++ page are printed by the
    /// image's Objective-C section, and `SemanticType` has no token that tells
    /// an Objective-C class from a C++ one, so a C++ page links an Objective-C
    /// class as a C++ class and a C union as a C++ namespace
    /// (`ContentInterface.linkTargetKind`). An Objective-C class for
    /// `.cPlusPlus(.class)`, a C union for `.cPlusPlus(.namespace)`, in the
    /// same image; `nil` for any other kind.
    nonisolated func objectiveCCounterpart(ofUnresolved object: RuntimeObject) -> RuntimeObject? {
        let counterpartKind: RuntimeObjectKind
        switch object.kind {
        case .cPlusPlus(.class): counterpartKind = .objc(.type(.class))
        case .cPlusPlus(.namespace): counterpartKind = .c(.union)
        default: return nil
        }
        return RuntimeObject(name: object.name, displayName: object.displayName, kind: counterpartKind, imagePath: object.imagePath, children: [])
    }

    /// The fields of the record the class `qualifiedName` claimed, printed by
    /// the image's Objective-C section with the options an Objective-C header
    /// is printed with (`objcHeaderInterface(of:in:options:)`), so that they
    /// read as the lines between the braces of the record's C page. `nil` for
    /// a class that claimed none. Never builds the Objective-C section: the
    /// claim was made with it, and `cPlusPlusInterface(of:in:options:)` builds
    /// it before claiming, so it exists unless the image's index was dropped
    /// since.
    private func dataMembers(ofClassNamed qualifiedName: String, in cPlusPlusSection: any RuntimeCPlusPlusSectioning, options: RuntimeObjectInterface.GenerationOptions) async -> SemanticString? {
        guard let record = await cPlusPlusSection.encodedRecord(ofClassNamed: qualifiedName),
              let objcSection = await objcSectionFactory.existingSection(for: cPlusPlusSection.imagePath)
        else { return nil }
        return await objcSection.dataMembers(of: record, using: options.objcHeaderOptions, transformer: options.transformer.objc)
    }
}
