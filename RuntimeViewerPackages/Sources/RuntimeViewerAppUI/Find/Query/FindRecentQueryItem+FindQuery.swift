#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKitPlus
import IDEKit
import RuntimeViewerAppCore

extension FindRecentQueryItem where Payload == FindQuery {
    /// The row of `query` in the query field's menu: its title with the patterns drawn between the
    /// quotes as the field draws them. Choosing it puts the query's text and patterns in the field.
    public init(_ query: FindQuery) {
        self.init(
            payload: query,
            title: FindRecentQueries.title(for: query),
            attributedTitle: { font in FindRecentQueries.attributedTitle(for: query, font: font) },
            findPatternComponents: query.term.findPatternComponents
        )
    }
}

#endif
