import Foundation

/// Which of an image's encoded records — the structs and unions its
/// Objective-C type encodings define — its C++ section claims, and where each
/// one goes (proposal `cplusplus-records-from-objc-encodings`):
///
/// - a record whose tag names exactly one class of the tree, compared by
///   ``comparableName(_:)`` with the class's last name component, merges into
///   that class, whatever its encodings say: no object is added;
/// - a record naming no class, or several, whose encodings show it to be C++
///   (`RuntimeObjCEncodedRecord.isCPlusPlusByEncoding`) is listed as a class
///   of its own at the top of the tree, named as the encodings spell it, the
///   specializations gathered under their template as
///   `CPlusPlusObjectTreeBuilder` gathers them;
/// - any other record is not claimed and stays in the C list.
///
/// A class claims one record: a second record naming the same class is not
/// claimed. A standalone record whose name an object at the top of the tree
/// already has is not claimed either, so that no two objects share a name.
///
/// Works on plain values, so that its rules are tested on made-up trees.
struct CPlusPlusEncodedRecordClaim: Sendable {
    /// The tree with the standalone records added at its top.
    let objects: [RuntimeObject]
    /// The record each claiming class prints the data members of, by the
    /// class's qualified name; standalone records included.
    let recordsByClassName: [String: RuntimeObjCEncodedRecord]
    /// Every claimed record: what the C list leaves out.
    let claimedRecords: Set<RuntimeObjCEncodedRecord>
    /// The standalone records' names: classes known from encodings only.
    let standaloneClassNames: Set<String>

    /// The qualified names of the tree's classes — nested ones and the
    /// specializations under template nodes included — by the comparable form
    /// of their last name component. Standalone records are not in it.
    private let classNamesByComparableComponent: [String: [String]]

    init(records: [RuntimeObjCEncodedRecord], objects: [RuntimeObject], imagePath: String) {
        var classNamesByComparableComponent: [String: [String]] = [:]
        func collectClasses(in objects: [RuntimeObject]) {
            for object in objects {
                if object.kind == .cPlusPlus(.class) {
                    classNamesByComparableComponent[Self.comparableName(object.displayName), default: []].append(object.name)
                }
                collectClasses(in: object.children)
            }
        }
        collectClasses(in: objects)

        var recordsByClassName: [String: RuntimeObjCEncodedRecord] = [:]
        var claimedRecords: Set<RuntimeObjCEncodedRecord> = []
        var standaloneClassNames: Set<String> = []
        var standaloneClasses: [CPlusPlusObjectTreeBuilder.ClassName] = []
        var takenTopLevelNames = Self.topLevelNames(in: objects)
        for record in records {
            let namesakes = classNamesByComparableComponent[Self.comparableName(record.name)] ?? []
            if namesakes.count == 1, let className = namesakes.first {
                guard recordsByClassName[className] == nil else { continue }
                recordsByClassName[className] = record
                claimedRecords.insert(record)
            } else if record.isCPlusPlusByEncoding, takenTopLevelNames.insert(record.name).inserted {
                standaloneClasses.append(CPlusPlusObjectTreeBuilder.ClassName(path: [record.name], baseName: Self.templateName(of: record.name)))
                standaloneClassNames.insert(record.name)
                recordsByClassName[record.name] = record
                claimedRecords.insert(record)
            }
        }
        let claimedObjects = CPlusPlusObjectTreeBuilder.addingTopLevelClasses(standaloneClasses, to: objects, imagePath: imagePath)

        self.objects = claimedObjects
        self.recordsByClassName = recordsByClassName
        self.claimedRecords = claimedRecords
        self.standaloneClassNames = standaloneClassNames
        self.classNamesByComparableComponent = classNamesByComparableComponent
    }

    /// The qualified name of the one class whose last name component is
    /// `component`, compared by ``comparableName(_:)``; `nil` for none or
    /// several. Classes known from encodings only are not asked.
    func uniqueClassName(withComponent component: String) -> String? {
        guard let classNames = classNamesByComparableComponent[Self.comparableName(component)], classNames.count == 1 else { return nil }
        return classNames.first
    }

    /// `name` as names are compared: without white space and without libc++'s
    /// inline namespace `__1::`. An encoding writes `std::allocator<CALayer *>`
    /// where the symbols write `std::__1::allocator<CALayer*>`.
    static func comparableName(_ name: String) -> String {
        String(name.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
            .replacingOccurrences(of: "__1::", with: "")
    }

    /// `name` without its template arguments: everything before the first
    /// `<`, or `name` itself.
    private static func templateName(of name: String) -> String {
        guard let argumentsStart = name.firstIndex(of: "<") else { return name }
        return String(name[..<argumentsStart])
    }

    /// The names of the objects at the top of `objects` and directly under
    /// its template nodes, which stand for no name of their own.
    private static func topLevelNames(in objects: [RuntimeObject]) -> Set<String> {
        var names: Set<String> = []
        for object in objects {
            if object.kind == .cPlusPlus(.classTemplate) {
                names.formUnion(object.children.map(\.name))
            } else {
                names.insert(object.name)
            }
        }
        return names
    }
}
