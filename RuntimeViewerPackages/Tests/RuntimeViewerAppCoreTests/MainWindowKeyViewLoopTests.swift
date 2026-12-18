import Foundation
import Testing

/// The main window works out its key view loop only when Tab needs it (proposal
/// `sidebar-scrolling-new-row-cost`): with `autorecalculatesKeyViewLoop` off, AppKit lays out every row
/// view a table brings on screen and sorts it into the loop as the row appears, which dragging the
/// sidebar's scroller knob paid for a whole screen of rows on every frame. The window lives in the app
/// target, which no test links, so this reads its source — comments and strings left out — as
/// `AppTargetBoundaryTests` does.
@Suite("The main window recalculates its key view loop on demand")
struct MainWindowKeyViewLoopTests {
    private static let sourceRelativePath = "RuntimeViewerUsingAppKit/RuntimeViewerUsingAppKit/Main/MainWindowController.swift"

    @Test("MainWindow turns autorecalculatesKeyViewLoop on as it is made")
    func mainWindowRecalculatesKeyViewLoopOnDemand() throws {
        let sourceURL = PackageSourceScan.repositoryDirectoryURL.appendingPathComponent(Self.sourceRelativePath)
        let code = SwiftSourceText.codeOnlyLines(of: try String(contentsOf: sourceURL, encoding: .utf8))
            .joined(separator: "\n")
        let mainWindowStart = try #require(code.range(of: "final class MainWindow: NSWindow {"), "MainWindow is no longer declared in \(Self.sourceRelativePath)")
        let mainWindowEnd = code.range(of: "final class MainWindowController", range: mainWindowStart.upperBound ..< code.endIndex)?.lowerBound ?? code.endIndex
        let mainWindow = String(code[mainWindowStart.lowerBound ..< mainWindowEnd])
        let initializer = try #require(mainWindow.range(of: "init() {"))
        let initializerBody = String(mainWindow[initializer.upperBound...].prefix { $0 != "}" })

        #expect(initializerBody.contains("enableKeyViewLoopRecalculationOnDemand()"), "MainWindow.init() no longer turns the on-demand key view loop on")
        #expect(mainWindow.contains("autorecalculatesKeyViewLoop = true"))
    }
}
