import AppKit
import Testing
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// The system symbols RuntimeViewerAppCore draws. They are named by string since the module stopped
/// depending on SFSymbols (proposal `app-core-ui-split`), so a misspelt name is caught here
/// rather than by SFSymbols' typed cases at compile time.
@Suite("System symbols")
struct SystemSymbolTests {
    @Test("The system has every symbol the module draws", arguments: SystemSymbol.allCases)
    func systemHasSymbol(symbol: SystemSymbol) {
        #expect(
            NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: nil) != nil,
            "the system has no symbol named \(symbol.rawValue)"
        )
    }

    /// The runtime object commands' symbols and the iOS content pane's — Jump to Definition, forward and
    /// the tab button, Close Tab — are named here, so neither platform spells one by hand.
    @Test(
        "The module names the symbols of the object commands and the iOS content pane",
        arguments: [
            "plus.square.on.square", "inset.filled.righthalf.rectangle", "swift", "magnifyingglass", "doc.on.doc",
            "arrow.turn.down.right", "chevron.forward", "square.on.square", "xmark",
        ]
    )
    func moduleNamesSymbol(name: String) {
        #expect(SystemSymbol(rawValue: name) != nil, "no case names \(name)")
    }

    @Test("Asking for a symbol the system does not have stops the process, as SFSymbols did")
    func missingSymbolStopsTheProcess() async {
        await #expect(processExitsWith: .failure) {
            _ = SystemSymbol.image(named: "runtimeviewer.no.such.symbol")
        }
    }
}
