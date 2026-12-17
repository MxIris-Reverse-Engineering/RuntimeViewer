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
/// first too, and prints the data members of the record its class claimed.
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
    /// its image's encoded records if it can, with the data members of the
    /// record its class claimed.
    func cPlusPlusInterface(of object: RuntimeObject, in cPlusPlusSection: any RuntimeCPlusPlusSectioning, options: RuntimeObjectInterface.GenerationOptions) async throws -> RuntimeObjectInterface {
        await adoptEncodedRecordsIfPossible(forImageAt: cPlusPlusSection.imagePath)
        let dataMembers = await dataMembers(ofClassNamed: object.name, in: cPlusPlusSection, options: options)
        return try await cPlusPlusSection.interface(for: object, options: options, dataMembers: dataMembers)
    }

    /// The fields of the record the class `qualifiedName` claimed, printed by
    /// the image's Objective-C section with the options an Objective-C header
    /// is printed with (`objcHeaderInterface(of:in:options:)`), so that they
    /// read as the lines between the braces of the record's C page. `nil` for
    /// a class that claimed none. Never builds the Objective-C section: the
    /// claim was made with it, so it exists unless the image's index was
    /// dropped since.
    private func dataMembers(ofClassNamed qualifiedName: String, in cPlusPlusSection: any RuntimeCPlusPlusSectioning, options: RuntimeObjectInterface.GenerationOptions) async -> SemanticString? {
        guard let record = await cPlusPlusSection.encodedRecord(ofClassNamed: qualifiedName),
              let objcSection = await objcSectionFactory.existingSection(for: cPlusPlusSection.imagePath)
        else { return nil }
        return await objcSection.dataMembers(of: record, using: options.objcHeaderOptions, transformer: options.transformer.objc)
    }
}
