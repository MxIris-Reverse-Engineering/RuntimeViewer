import Foundation
import RuntimeViewerCore
import RuntimeViewerCrossReferences

/// What the Find navigator looks for — the second component of its mode
/// path (`Find ▸ Text ▸ Containing`), in the order Xcode lists its own.
public enum FindMode: String, CaseIterable, Hashable, Sendable, Codable {
    case text
    case regularExpression
    case ancestorTypes
    case descendantTypes
    case conformingTypes
    case members
    /// Who calls a method, property or function, a level at a time; Xcode's Call Hierarchy,
    /// which it lists after the type modes (`displayOrder` 8 in `IDEFoundation.xcplugindata`).
    case callHierarchy
    /// What a method, property or function calls, a level at a time. Xcode has no such query.
    case callees
    /// The functions that reference a type. Xcode's closest query is Symbols with Include
    /// References, which finds a symbol's occurrences in source.
    case typeReferences

    public var title: String {
        switch self {
        case .text: "Text"
        case .regularExpression: "Regular Expression"
        case .ancestorTypes: "Ancestor Types"
        // Xcode's spelling, the `displayName` IDEFoundation declares.
        case .descendantTypes: "Descendent Types"
        case .conformingTypes: "Conforming Types"
        case .members: "Members"
        case .callHierarchy: "Call Hierarchy"
        case .callees: "Callees"
        case .typeReferences: "Type References"
        }
    }

    /// The search field's placeholder, named after what is typed there.
    public var searchFieldPlaceholder: String {
        switch self {
        case .text: "Text"
        case .regularExpression: "Regular Expression"
        case .ancestorTypes, .descendantTypes, .conformingTypes: "Type Name"
        case .members: "Member Name"
        // Xcode's `queryTermPlaceholderText` for Call Hierarchy.
        case .callHierarchy, .callees: "Method, Property, or Function"
        case .typeReferences: "Type Name"
        }
    }

    /// Whether the third path component offers the text match styles: Text,
    /// the relationship modes and the cross-reference modes, the queries Xcode
    /// declares `supportsAnchoring` for (Call Hierarchy among them). Regular
    /// Expression is a pattern of its own and offers none, in Xcode too.
    public var hasTextMatchStyles: Bool { self == .text || relationship != nil || crossReferenceDirection != nil }

    /// Whether the third path component offers the member match styles, and
    /// the scope row the member kinds.
    public var hasMemberKinds: Bool { self == .members }

    /// Whether find patterns can be inserted into the query field: in Text
    /// alone, the one query Xcode declares `supportsPatterns` for
    /// (`-[IDEFindNavigatorQueryParametersController supportsPatterns]`). The
    /// patterns already in the field stay when the mode changes, as in Xcode,
    /// and search in any mode.
    public var supportsPatterns: Bool { self == .text }

    /// The relationship a relationship mode walks; `nil` for the others.
    public var relationship: RuntimeTypeRelationship? {
        switch self {
        case .ancestorTypes: .ancestors
        case .descendantTypes: .descendants
        case .conformingTypes: .conformers
        case .text, .regularExpression, .members, .callHierarchy, .callees, .typeReferences: nil
        }
    }

    /// What a cross-reference mode loads under each row; `nil` for the other
    /// modes.
    public var crossReferenceDirection: FindCrossReferenceDirection? {
        switch self {
        case .callHierarchy: .callers
        case .callees: .callees
        case .typeReferences: .typeReferences
        case .text, .regularExpression, .ancestorTypes, .descendantTypes, .conformingTypes, .members: nil
        }
    }

    /// Whether the results are a tree whose rows load what is below them when
    /// they are first expanded. Xcode disables the bottom filter for such a tree
    /// (`-[IDEFindNavigator enableFilter]` is `!lazilyFaultsChildren`): the rows
    /// not loaded yet could not be matched.
    public var loadsChildrenLazily: Bool { crossReferenceDirection != nil }

    /// Whether the scope limits the search: every mode but Callees, which reads
    /// the one function a row stands for. Xcode keeps the scope out of its Call
    /// Hierarchy altogether; here it limits where callers are looked for.
    public var usesScope: Bool { self != .callees }

    /// Whether results come out of the interface corpus (and so depend on it
    /// being built) rather than out of the relationship tables. The call modes
    /// find their methods, properties and functions there.
    public var readsCorpus: Bool {
        switch self {
        case .text, .regularExpression, .members, .callHierarchy, .callees: true
        case .ancestorTypes, .descendantTypes, .conformingTypes, .typeReferences: false
        }
    }
}

extension FindMode {
    /// The modes this build offers, in `allCases` order: without cross
    /// references (`RuntimeCrossReferences.isAvailable`, false in a build from
    /// the public sources), Call Hierarchy, Callees and Type References are
    /// left out. Every list of modes the user picks from reads this, never
    /// `allCases`.
    public static var availableCases: [FindMode] {
        allCases.filter { $0.crossReferenceDirection == nil || RuntimeCrossReferences.isAvailable }
    }
}

/// What a cross-reference mode loads under a row: who calls it, what it
/// calls, or which functions reference it.
public enum FindCrossReferenceDirection: String, Hashable, Sendable, Codable {
    case callers
    case callees
    case typeReferences
}

/// The third path component in text and relationship modes: Xcode's four
/// match styles. One choice serves all of those modes, as Xcode keeps one
/// anchoring for every query: Matching Word picked in Text mode is still
/// picked in Ancestor Types.
public enum FindTextMatchStyle: String, CaseIterable, Hashable, Sendable, Codable {
    case containing
    case matchingWord
    case startingWith
    case endingWith

    public var title: String {
        switch self {
        case .containing: "Containing"
        case .matchingWord: "Matching Word"
        case .startingWith: "Starting With"
        case .endingWith: "Ending With"
        }
    }

    public var matchMode: RuntimeInterfaceSearchMatchMode {
        switch self {
        case .containing: .containing
        case .matchingWord: .matchingWord
        case .startingWith: .startingWith
        case .endingWith: .endingWith
        }
    }
}

/// The third path component in member mode: the text match styles, matched
/// against member names under the text search's rules, plus a regular
/// expression — which text mode offers as a mode of its own, as Xcode does.
public enum FindMemberMatchStyle: String, CaseIterable, Hashable, Sendable, Codable {
    case containing
    case matchingWord
    case startingWith
    case endingWith
    case regularExpression

    public var title: String {
        switch self {
        case .containing: FindTextMatchStyle.containing.title
        case .matchingWord: FindTextMatchStyle.matchingWord.title
        case .startingWith: FindTextMatchStyle.startingWith.title
        case .endingWith: FindTextMatchStyle.endingWith.title
        case .regularExpression: FindMode.regularExpression.title
        }
    }

    public var matchMode: RuntimeInterfaceSearchMatchMode {
        switch self {
        case .containing: .containing
        case .matchingWord: .matchingWord
        case .startingWith: .startingWith
        case .endingWith: .endingWith
        case .regularExpression: .regularExpression
        }
    }
}

/// The member kinds, offered in the scope row while the mode is Members.
public enum FindMemberKindFilter: Hashable, Sendable, Codable {
    case any
    case kind(RuntimeMemberKind)

    public static let allCases: [FindMemberKindFilter] = [.any] + RuntimeMemberKind.allCases.map(FindMemberKindFilter.kind)

    public var title: String {
        switch self {
        case .any: "Any Member"
        case .kind(let kind): kind.displayName
        }
    }

    /// The kind set a `RuntimeMemberSearchQuery` takes: `nil` for any.
    public var kinds: Set<RuntimeMemberKind>? {
        switch self {
        case .any: nil
        case .kind(let kind): [kind]
        }
    }
}

/// The images a search reads — the scope row's button.
public enum FindScope: Hashable, Sendable, Codable {
    /// Every image a text or member search can read: the indexed ones and
    /// those searchable without their index (proposal
    /// `corpus-first-search-indexing`). The default. The relationship and
    /// cross-reference modes read an image's index, so they read the indexed
    /// images of it.
    case allSearchableImages
    /// Every image indexed when the search runs, without the images
    /// searchable without their index. Stored by every version before
    /// `allSearchableImages` existed, when the two were the same images.
    case allIndexedImages
    /// The image the sidebar lists, `DocumentState.currentImageNode`, as it
    /// is when the search runs.
    case currentImage
    /// The images picked in the scope chooser, or the ones the results on
    /// screen came from; never empty.
    case images(Set<String>)

    /// `Searchable Images`, `Indexed Images`, `Current Image`, `Foundation`,
    /// `3 Images`: the scope
    /// as the scope menu names it and as the scope button's title says it
    /// after `In`. Xcode takes both from one
    /// `+[IDEBatchFindNamedScope titleForNamedScope:inWorkspace:]`.
    public var name: String {
        switch self {
        case .allSearchableImages:
            "Searchable Images"
        case .allIndexedImages:
            "Indexed Images"
        case .currentImage:
            "Current Image"
        case .images(let imagePaths):
            if imagePaths.count == 1, let imagePath = imagePaths.first {
                Self.imageName(of: imagePath)
            } else {
                "\(imagePaths.count) Images"
            }
        }
    }

    /// `In Searchable Images`, `In Indexed Images`, `In Current Image`,
    /// `In Foundation`, `In 3 Images`.
    public var title: String { "In \(name)" }

    /// Whether the scope button draws its title in the accent colour: every
    /// scope but the default one, as
    /// `-[IDEFindNavigatorQueryParametersController refreshUserInterface:]`
    /// accents every scope but the workspace.
    public var isAccented: Bool { self != .allSearchableImages }

    /// An image's name wherever the navigators show one — Find's scope, result rows and summary
    /// bar, and the Report navigator's rows: its file name, extension included.
    public static func imageName(of imagePath: String) -> String {
        (imagePath as NSString).lastPathComponent
    }
}

/// Everything the navigator sends to the engine for one search.
///
/// `Codable` for the recent queries, which outlive the app.
public struct FindQuery: Hashable, Sendable, Codable {
    public var mode: FindMode = .text
    /// What the query field holds: text, and the find patterns among it.
    public var term: FindQueryTerm = FindQueryTerm()
    /// The match style of Text and the relationship modes, one for all of them.
    public var textMatchStyle: FindTextMatchStyle = .containing
    /// Kept apart from `textMatchStyle`: it can be a regular expression,
    /// which text mode reaches through a mode of its own.
    public var memberMatchStyle: FindMemberMatchStyle = .containing
    public var memberKindFilter: FindMemberKindFilter = .any
    public var isCaseSensitive: Bool = false
    public var scope: FindScope = .allSearchableImages
    /// What a cross-reference mode starts from when a command named it — Find
    /// Call Hierarchy on a member in the content pane or on a result row —
    /// with its name in `term`. `nil` matches `term` against names instead.
    /// Xcode's `-[IDEFindNavigatorQueryParametersController
    /// initiateCallHierarchyQueryWithSymbol:]` hands its query the symbol the
    /// same way.
    public var crossReferenceRoot: FindCrossReferenceRoot?

    public init(
        mode: FindMode = .text,
        term: FindQueryTerm = FindQueryTerm(),
        textMatchStyle: FindTextMatchStyle = .containing,
        memberMatchStyle: FindMemberMatchStyle = .containing,
        memberKindFilter: FindMemberKindFilter = .any,
        isCaseSensitive: Bool = false,
        scope: FindScope = .allSearchableImages,
        crossReferenceRoot: FindCrossReferenceRoot? = nil
    ) {
        self.mode = mode
        self.term = term
        self.textMatchStyle = textMatchStyle
        self.memberMatchStyle = memberMatchStyle
        self.memberKindFilter = memberKindFilter
        self.isCaseSensitive = isCaseSensitive
        self.scope = scope
        self.crossReferenceRoot = crossReferenceRoot
    }

    /// The query a command runs for `root` in a cross-reference mode: its name
    /// in the field, and the scope back at its default, as Xcode's Find Call
    /// Hierarchy resets it (`-[IDEFindNavigatorCommands
    /// initiateCallHierarchyQueryWithSymbol:inWorkspaceTabController:]`). The
    /// match style and the case are left as they were; they do not apply to a
    /// root.
    public func crossReferenceQuery(_ mode: FindMode, for root: FindCrossReferenceRoot) -> FindQuery {
        var query = self
        query.mode = mode
        query.term = FindQueryTerm(text: root.title)
        query.scope = .allSearchableImages
        query.crossReferenceRoot = root
        return query
    }

    /// A query for text alone, with no patterns.
    public init(
        mode: FindMode = .text,
        text: String,
        textMatchStyle: FindTextMatchStyle = .containing,
        memberMatchStyle: FindMemberMatchStyle = .containing,
        memberKindFilter: FindMemberKindFilter = .any,
        isCaseSensitive: Bool = false,
        scope: FindScope = .allSearchableImages
    ) {
        self.init(
            mode: mode,
            term: FindQueryTerm(text: text),
            textMatchStyle: textMatchStyle,
            memberMatchStyle: memberMatchStyle,
            memberKindFilter: memberKindFilter,
            isCaseSensitive: isCaseSensitive,
            scope: scope
        )
    }

    public var isEmpty: Bool { term.isEmpty }

    /// What a text or regular expression search sends the engine.
    public var textSearchText: FindSearchText {
        term.searchText(literalMatchMode: textMatchStyle.matchMode, isRegularExpression: mode == .regularExpression)
    }

    /// What a member search sends the engine.
    public var memberSearchText: FindSearchText {
        term.searchText(literalMatchMode: memberMatchStyle.matchMode, isRegularExpression: memberMatchStyle == .regularExpression)
    }

    /// What a relationship search sends the engine, which runs a regular
    /// expression over a type's qualified name.
    public var relationshipSearchText: FindSearchText {
        term.searchText(literalMatchMode: textMatchStyle.matchMode, isRegularExpression: false)
    }
}
