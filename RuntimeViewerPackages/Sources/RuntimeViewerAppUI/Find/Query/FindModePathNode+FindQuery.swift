#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKitPlus
import IDEKit
import RuntimeViewerAppCore

extension FindModePathControlAdapter where ChoiceIdentifier == FindModePathChoice {
    /// Puts the Find page's mode path, `Find ▸ Text ▸ Containing`, on `pathControl`: every mode, each
    /// with its match styles.
    public convenience init(pathControl: NSPopUpPathControl) {
        self.init(pathControl: pathControl, rootNode: .findModes())
    }

    /// Shows the view model's path. Its first component, `Find`, is the tree's root and stands for no
    /// choice.
    public func show(_ path: [FindModePathComponent]) {
        show(choices: path.compactMap(\.choice))
    }
}

extension FindModePathNode where ChoiceIdentifier == FindModePathChoice {
    /// The whole tree, from `FindModePathComponent.path(for:)` — the rule the view model's path comes
    /// from: the modes the build offers, and under a mode what the path of a query in that mode ends in.
    static func findModes() -> FindModePathNode {
        let defaultPath = FindModePathComponent.path(for: FindQuery())
        return FindModePathNode(
            title: defaultPath[0].title,
            children: defaultPath[1].menuChoices.map { modeChoice in
                var modeNode = FindModePathNode(modeChoice)
                if case .mode(let mode) = modeChoice {
                    let modePath = FindModePathComponent.path(for: FindQuery(mode: mode))
                    if modePath.count > 2 {
                        modeNode.children = modePath[2].menuChoices.map(FindModePathNode.init)
                    }
                }
                return modeNode
            }
        )
    }

    private init(_ choice: FindModePathChoice) {
        self.init(
            title: choice.title,
            choice: choice,
            isAccented: choice.isAccented,
            isPrecededBySeparator: choice.isPrecededBySeparator
        )
    }
}

#endif
