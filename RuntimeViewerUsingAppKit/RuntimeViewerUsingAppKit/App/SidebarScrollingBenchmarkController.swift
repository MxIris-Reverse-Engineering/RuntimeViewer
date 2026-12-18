#if DEBUG
import AppKit
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerUI
import RuntimeViewerArchitectures
import RuntimeViewerApplication
import DependenciesMacros

/// Debug ▸ Measure Sidebar Scrolling and Debug ▸ Record Sidebar Frames: times the frames of the
/// sidebar's list in the main window as it scrolls — the first scrolls the list itself, back and
/// forth at a steady and at a fast speed, from the top and from the middle, then with trackpad
/// flicks and a fast-turned mouse wheel, posted to the app as scroll-wheel events
/// (`ScrollViewScrollingBenchmark`); the second only
/// records while the user scrolls it, for ten seconds. Each pass is logged under the
/// `SidebarScrollBenchmark` category, and the run is shown in an alert on the window.
///
/// For a run nobody watches, on another Mac, start the app with
/// `-SidebarScrollBenchmarkImage <name>` — an image's file name, such as `UIKitCore`, or its
/// path: it opens a window on My Mac, takes the sidebar into that image, waits for the list to
/// settle, measures and logs as the menu item does, and with `-SidebarScrollBenchmarkQuitsWhenDone
/// YES` quits. The log lines are the result:
/// `log show --last 10m --predicate 'eventMessage CONTAINS "[SidebarScrollBenchmark]"'`.
///
/// Compare a long list with a short one in the same build: the numbers are the frames' cost on
/// that Mac and its display, and a Debug build's own code is not optimized.
@MainActor
@Loggable
final class SidebarScrollingBenchmarkController: NSObject {
    fileprivate static let shared = SidebarScrollingBenchmarkController()

    private static let measurementPasses: [ScrollViewScrollingBenchmark.Pass] = [
        .init(name: "steady, from the top", motion: .steady(pointsPerSecond: 1200, startFraction: 0), duration: 4),
        .init(name: "steady, from the middle", motion: .steady(pointsPerSecond: 1200, startFraction: 0.5), duration: 4),
        .init(name: "fast, from the top", motion: .steady(pointsPerSecond: 6000, startFraction: 0), duration: 4),
        .init(name: "fast, from the middle", motion: .steady(pointsPerSecond: 6000, startFraction: 0.5), duration: 4),
        .init(name: "trackpad flicks to the scroll view", motion: .flicks(pointsPerEvent: 40, delivery: .scrollView), duration: 6),
        .init(name: "trackpad flicks through the window server", motion: .flicks(pointsPerEvent: 40, delivery: .process), duration: 6),
        .init(name: "trackpad flicks through the event queue", motion: .flicks(pointsPerEvent: 40, delivery: .applicationQueue), duration: 6),
        .init(name: "mouse wheel to the scroll view", motion: .wheelTicks(linesPerTick: 3, framesBetweenTicks: 3, delivery: .scrollView), duration: 6),
        .init(name: "mouse wheel through the window server", motion: .wheelTicks(linesPerTick: 3, framesBetweenTicks: 3, delivery: .process), duration: 6),
        .init(name: "mouse wheel through the event queue", motion: .wheelTicks(linesPerTick: 3, framesBetweenTicks: 3, delivery: .applicationQueue), duration: 6),
    ]

    private static let recordingPass = ScrollViewScrollingBenchmark.Pass(name: "recorded while scrolled by hand", motion: .none, duration: 10)

    private static let launchImageDefaultsKey = "SidebarScrollBenchmarkImage"

    private static let launchQuitsWhenDoneDefaultsKey = "SidebarScrollBenchmarkQuitsWhenDone"

    private var isRunning = false

    private override init() { super.init() }

    // MARK: - Menu Items

    @objc func measureSidebarScrolling(_ sender: Any?) {
        runFromMenu(Self.measurementPasses, title: "Sidebar Scrolling")
    }

    @objc func recordSidebarFrames(_ sender: Any?) {
        runFromMenu([Self.recordingPass], title: "Sidebar Frames")
    }

    private func runFromMenu(_ passes: [ScrollViewScrollingBenchmark.Pass], title: String) {
        guard !isRunning, let outlineView = Self.sidebarListOnScreen(in: NSApp.mainWindow ?? NSApp.keyWindow) else {
            NSSound.beep()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let report = await measure(outlineView, passes: passes)
            let alert = NSAlert()
            alert.messageText = "\(title): \(report.listDescription)"
            alert.informativeText = report.lines.joined(separator: "\n\n")
            if let window = outlineView.window {
                alert.beginSheetModal(for: window) { _ in }
            } else {
                alert.runModal()
            }
        }
    }

    // MARK: - At Launch

    /// Starts the unattended run when the command line asks for one; does nothing otherwise.
    func startIfRequestedAtLaunch() {
        guard let imageName = UserDefaults.standard.string(forKey: Self.launchImageDefaultsKey) else { return }
        let quitsWhenDone = UserDefaults.standard.bool(forKey: Self.launchQuitsWhenDoneDefaultsKey)
        Task { [weak self] in
            guard let self else { return }
            await runUnattended(imageName: imageName)
            if quitsWhenDone {
                NSApp.terminate(nil)
            }
        }
    }

    private func runUnattended(imageName: String) async {
        #log(.default, category: .sidebarScrollBenchmark, "unattended run for \(imageName, privacy: .public)")

        // At launch the Welcome window stands in for a document window; open one on My Mac.
        try? await Task.sleep(for: .seconds(2))
        if NSDocumentController.shared.documents.isEmpty {
            (NSDocumentController.shared as? DocumentController)?.newDocumentWithoutPointerAnimation(nil)
        }
        guard let document = await Self.poll(timeout: 30, { NSDocumentController.shared.documents.first as? Document }),
              let window = document.windowControllers.first?.window
        else {
            #log(.error, category: .sidebarScrollBenchmark, "no document window to measure in")
            return
        }
        window.makeKeyAndOrderFront(nil)

        let documentState = document.documentState
        guard let imageNode = await Self.poll(timeout: 120, { Self.imageNode(named: imageName, in: documentState.runtimeEngine.imageNodes) }) else {
            #log(.error, category: .sidebarScrollBenchmark, "the engine lists no image named \(imageName, privacy: .public)")
            return
        }
        // What opening the image from Open Quickly does: its image page, which indexes it, and the
        // sidebar's list of its objects.
        documentState.selectionRouter.trigger(.openImage(imageNode.path, in: .focusedTab))
        documentState.selectionRouter.trigger(.switchImage(imageNode))

        guard let outlineView = await waitForSettledSidebarList(in: window, timeout: 600) else {
            #log(.error, category: .sidebarScrollBenchmark, "the sidebar's list of \(imageName, privacy: .public) never settled")
            return
        }
        _ = await measure(outlineView, passes: Self.measurementPasses)
    }

    /// The sidebar's list once it has rows and has kept the same number of them for three
    /// seconds: the list reloads as the image's indexing goes on.
    private func waitForSettledSidebarList(in window: NSWindow, timeout: TimeInterval) async -> StatefulOutlineView? {
        let deadline = Date().addingTimeInterval(timeout)
        var lastRowCount = -1
        var unchangedSince = Date()
        while Date() < deadline {
            if let outlineView = Self.sidebarListOnScreen(in: window), outlineView.numberOfRows > 0, outlineView.identifier?.rawValue.contains("RuntimeObject") == true {
                if outlineView.numberOfRows != lastRowCount {
                    lastRowCount = outlineView.numberOfRows
                    unchangedSince = Date()
                } else if Date().timeIntervalSince(unchangedSince) >= 3 {
                    return outlineView
                }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    // MARK: - Measuring

    private struct Report {
        let listDescription: String
        let lines: [String]
    }

    private func measure(_ outlineView: StatefulOutlineView, passes: [ScrollViewScrollingBenchmark.Pass]) async -> Report {
        isRunning = true
        defer { isRunning = false }
        let listDescription = "\(outlineView.numberOfRows) rows of \(Int(outlineView.rowHeight)) pt in “\(outlineView.window?.title ?? "")”"
        #log(.default, category: .sidebarScrollBenchmark, "start: \(listDescription, privacy: .public)")
        guard let scrollView = outlineView.enclosingScrollView else {
            return Report(listDescription: listDescription, lines: [])
        }
        let benchmark = ScrollViewScrollingBenchmark(scrollView: scrollView)
        var lines: [String] = []
        for pass in passes {
            let result = await benchmark.run(pass)
            let line = Self.reportLine(for: result)
            lines.append(line)
            #log(.default, category: .sidebarScrollBenchmark, "\(line, privacy: .public)")
        }
        #log(.default, category: .sidebarScrollBenchmark, "done")
        return Report(listDescription: listDescription, lines: lines)
    }

    // MARK: - Finding Things

    /// The sidebar's list in `window`: the outline of the page on screen, whose identifier both
    /// sidebar pages give it (`com.JH.RuntimeViewer.Sidebar…`).
    private static func sidebarListOnScreen(in window: NSWindow?) -> StatefulOutlineView? {
        guard let contentView = window?.contentView else { return nil }
        var outlineViews: [StatefulOutlineView] = []
        collectOutlineViews(in: contentView, into: &outlineViews)
        return outlineViews
            .filter { outlineView in
                outlineView.identifier?.rawValue.hasPrefix("com.JH.RuntimeViewer.Sidebar") == true
                    && !outlineView.isHiddenOrHasHiddenAncestor
                    && outlineView.enclosingScrollView?.visibleRect.isEmpty == false
            }
            .max { $0.numberOfRows < $1.numberOfRows }
    }

    private static func collectOutlineViews(in view: NSView, into outlineViews: inout [StatefulOutlineView]) {
        if let outlineView = view as? StatefulOutlineView {
            outlineViews.append(outlineView)
            return
        }
        for subview in view.subviews {
            collectOutlineViews(in: subview, into: &outlineViews)
        }
    }

    /// The first image in the tree whose path is `name`, or whose file name is.
    private static func imageNode(named name: String, in rootNodes: [RuntimeImageNode]) -> RuntimeImageNode? {
        var pendingNodes = Array(rootNodes.reversed())
        while let node = pendingNodes.popLast() {
            if node.isLeaf {
                guard node.parent != nil else { continue }
                if node.path == name || (node.path as NSString).lastPathComponent == name {
                    return node
                }
            } else {
                pendingNodes.append(contentsOf: node.children.reversed())
            }
        }
        return nil
    }

    private static func poll<Value>(timeout: TimeInterval, _ probe: () -> Value?) async -> Value? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = probe() {
                return value
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return nil
    }

    // MARK: - Reporting

    private static func reportLine(for result: ScrollViewScrollingBenchmark.PassResult) -> String {
        let summary = result.summary
        let framesPerSecond = summary.nominalFrameDuration > 0 ? Int((1 / summary.nominalFrameDuration).rounded()) : 0
        var parts = ["\(result.pass.name): \(summary.frameCount) frames at \(framesPerSecond) Hz"]
        if case .steady = result.pass.motion {
            parts.append("scroll work median \(milliseconds(summary.medianWorkDuration)), p95 \(milliseconds(summary.percentile95WorkDuration)), max \(milliseconds(summary.maximumWorkDuration))")
        }
        let mainThreadSummary = result.mainThreadSummary
        parts.append("main thread busy median \(milliseconds(mainThreadSummary.medianWorkDuration)), p95 \(milliseconds(mainThreadSummary.percentile95WorkDuration)), max \(milliseconds(mainThreadSummary.maximumWorkDuration)), \(mainThreadSummary.framesOverBudget) frames over budget")
        parts.append("missed \(summary.missedFrameCount) frames, hitch \(String(format: "%.1f", summary.hitchTimeRatio)) ms/s")
        parts.append("scrolled \(Int(result.scrolledDistance)) pt")
        return parts.joined(separator: "; ")
    }

    private static func milliseconds(_ duration: TimeInterval) -> String {
        String(format: "%.2f ms", duration * 1000)
    }
}

extension SidebarScrollingBenchmarkController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        !isRunning && Self.sidebarListOnScreen(in: NSApp.mainWindow ?? NSApp.keyWindow) != nil
    }
}

private extension LogCategory {
    static let sidebarScrollBenchmark = LogCategory("SidebarScrollBenchmark", prefixesMessages: true)
}

// MARK: - Dependencies

extension DependencyValues {
    @DependencyEntry(liveValue: MainActor.assumeIsolated { SidebarScrollingBenchmarkController.shared })
    var sidebarScrollingBenchmarkController: SidebarScrollingBenchmarkController
}
#endif
