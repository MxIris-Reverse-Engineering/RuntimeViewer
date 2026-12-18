#if DEBUG
import AppKit
import FoundationToolbox
import RuntimeViewerUI
import RuntimeViewerArchitectures
import DependenciesMacros

/// Debug ▸ Measure Sidebar Scrolling and Debug ▸ Record Sidebar Frames: times the frames of the
/// sidebar's list in the main window as it scrolls — the first scrolls the list itself, back and
/// forth at a steady and at a fast speed, from the top and from the middle; the second only
/// records while the user scrolls it, for ten seconds. Each pass is logged under the
/// `SidebarScrollBenchmark` category, and the run is shown in an alert on the window.
///
/// Compare a long list with a short one in the same build: the numbers are the frames' cost on
/// this Mac and this display, and a Debug build's own code is not optimized.
@MainActor
@Loggable
final class SidebarScrollingBenchmarkController: NSObject {
    fileprivate static let shared = SidebarScrollingBenchmarkController()

    private static let measurementPasses: [ScrollViewScrollingBenchmark.Pass] = [
        .init(name: "steady, from the top", motion: .steady(pointsPerSecond: 1200, startFraction: 0), duration: 4),
        .init(name: "steady, from the middle", motion: .steady(pointsPerSecond: 1200, startFraction: 0.5), duration: 4),
        .init(name: "fast, from the top", motion: .steady(pointsPerSecond: 6000, startFraction: 0), duration: 4),
        .init(name: "fast, from the middle", motion: .steady(pointsPerSecond: 6000, startFraction: 0.5), duration: 4),
    ]

    private static let recordingPass = ScrollViewScrollingBenchmark.Pass(name: "recorded while scrolled by hand", motion: .none, duration: 10)

    private var isRunning = false

    private override init() { super.init() }

    @objc func measureSidebarScrolling(_ sender: Any?) {
        run(Self.measurementPasses, title: "Sidebar Scrolling")
    }

    @objc func recordSidebarFrames(_ sender: Any?) {
        run([Self.recordingPass], title: "Sidebar Frames")
    }

    private func run(_ passes: [ScrollViewScrollingBenchmark.Pass], title: String) {
        guard !isRunning, let outlineView = Self.sidebarListOnScreen(), let scrollView = outlineView.enclosingScrollView, let window = outlineView.window else {
            NSSound.beep()
            return
        }
        isRunning = true
        let listDescription = "\(outlineView.numberOfRows) rows of \(Int(outlineView.rowHeight)) pt in “\(window.title)”"
        #log(.default, category: .sidebarScrollBenchmark, "start: \(listDescription, privacy: .public)")

        Task { [weak self] in
            guard let self else { return }
            let benchmark = ScrollViewScrollingBenchmark(scrollView: scrollView)
            var reportLines: [String] = []
            for pass in passes {
                let result = await benchmark.run(pass)
                let line = Self.reportLine(for: result)
                reportLines.append(line)
                #log(.default, category: .sidebarScrollBenchmark, "\(line, privacy: .public)")
            }
            isRunning = false
            let alert = NSAlert()
            alert.messageText = "\(title): \(listDescription)"
            alert.informativeText = reportLines.joined(separator: "\n\n")
            if let window = scrollView.window {
                alert.beginSheetModal(for: window) { _ in }
            } else {
                alert.runModal()
            }
        }
    }

    /// The sidebar's list in the main window: the outline of the page on screen, whose identifier
    /// both sidebar pages give it (`com.JH.RuntimeViewer.Sidebar…`).
    private static func sidebarListOnScreen() -> StatefulOutlineView? {
        guard let contentView = (NSApp.mainWindow ?? NSApp.keyWindow)?.contentView else { return nil }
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

    private static func reportLine(for result: ScrollViewScrollingBenchmark.PassResult) -> String {
        let summary = result.summary
        let framesPerSecond = summary.nominalFrameDuration > 0 ? Int((1 / summary.nominalFrameDuration).rounded()) : 0
        var parts = ["\(result.pass.name): \(summary.frameCount) frames at \(framesPerSecond) Hz"]
        if result.pass.motion != .none {
            parts.append("work median \(milliseconds(summary.medianWorkDuration)), p95 \(milliseconds(summary.percentile95WorkDuration)), max \(milliseconds(summary.maximumWorkDuration)), \(summary.framesOverBudget) over budget")
        }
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
        !isRunning && Self.sidebarListOnScreen() != nil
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
