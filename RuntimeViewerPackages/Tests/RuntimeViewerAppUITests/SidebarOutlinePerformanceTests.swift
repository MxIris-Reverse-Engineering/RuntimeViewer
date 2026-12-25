import AppKit
import Foundation
import Testing
import AppKitPlus
import Dependencies
import RuntimeViewerCore
import RuntimeViewerArchitectures
import RuntimeViewerUI
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// What the runtime-object sidebar's outline costs on the main thread, and how that grows with the
/// number of rows: loading and reloading the list, scrolling it, typing in its filter field, and
/// expanding and collapsing a type with nested types. Every measured step ends with the layout and
/// display a run loop turn would do, so a step's time is what one frame has to absorb (8.3 ms at
/// 120 Hz).
///
/// The fixture is built like the sidebar's object list (`SidebarRuntimeObjectViewController` with
/// `supportsSections`): a `SectionedOutlineView` in the source list style bound through RxAppKit's
/// sections adapter to `SidebarRuntimeObjectSection`s of real `SidebarRuntimeObjectCellViewModel`s,
/// with a selection predicate and a forward delegate on the delegate proxy, and cells laid out and
/// bound as `RuntimeObjectCellView` is — that view lives in the app target, so this suite carries a
/// copy of its layout and its `bind(to:)`. The icons are drawn as the app draws them, with
/// `NSIcon` (`withIconRendering(_:_:)`): a test otherwise gets blank images. Each variant changes
/// one thing, so its difference from `sidebar` is what that one thing costs.
///
/// Off unless `RUNTIME_VIEWER_MEASURE_SIDEBAR_OUTLINE` is set: timings say nothing on a loaded
/// machine, and a normal run should not wait for them. One line is printed per measurement,
/// starting with `[SIDEBAR-OUTLINE-BENCHMARK]`. Measure an optimized build, as users run one —
/// RxSwift and the adapters are several times slower unoptimized — on a machine with no other
/// build going:
///
/// ```
/// RUNTIME_VIEWER_MEASURE_SIDEBAR_OUTLINE=1 queued-build swift test -c release -Xswiftc -enable-testing \
///     --scratch-path <scratch> --filter SidebarOutlinePerformanceTests
/// ```
///
/// Proposal `sidebar-outline-refresh-performance` records the numbers before and after it.
@Suite(
    "Sidebar outline cost",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["RUNTIME_VIEWER_MEASURE_SIDEBAR_OUTLINE"] != nil)
)
@MainActor
struct SidebarOutlinePerformanceTests {
    static let rowCounts = [2_000, 20_000]

    @Test("loading the list and reloading it", arguments: Variant.allCases, rowCounts)
    func loadingAndReloading(variant: Variant, rowCount: Int) {
        Self.withIconRendering(.live) { measureLoadingAndReloading(variant: variant, rowCount: rowCount) }
    }

    private func measureLoadingAndReloading(variant: Variant, rowCount: Int) {
        let fixture = Fixture(variant: variant, rowCount: rowCount)
        defer { fixture.tearDown() }

        let loading = Self.measure {
            fixture.apply(fixture.allSections)
            fixture.layoutAndDisplay()
        }
        // The same sections again: what every batch of background indexing comes to.
        var reloading: [Duration] = []
        for _ in 0 ..< 5 {
            reloading.append(Self.measure {
                fixture.apply(fixture.allSections)
                fixture.layoutAndDisplay()
            })
        }

        Self.report("load", variant: variant, rowCount: rowCount, durations: [loading])
        Self.report("reload", variant: variant, rowCount: rowCount, durations: reloading)
        #expect(fixture.outlineView.numberOfRows >= rowCount)
    }

    @Test("scrolling", arguments: Variant.allCases, rowCounts)
    func scrolling(variant: Variant, rowCount: Int) {
        Self.withIconRendering(.live) { measureScrolling(variant: variant, rowCount: rowCount) }
    }

    private func measureScrolling(variant: Variant, rowCount: Int) {
        let fixture = Fixture(variant: variant, rowCount: rowCount)
        defer { fixture.tearDown() }
        fixture.apply(fixture.allSections)
        fixture.layoutAndDisplay()

        let documentHeight = fixture.outlineView.bounds.height
        let visibleHeight = fixture.scrollView.contentView.bounds.height
        let regions: [(name: String, originY: CGFloat)] = [
            ("top", 0),
            ("middle", (documentHeight / 2).rounded()),
            ("bottom", max(0, documentHeight - visibleHeight * 4).rounded()),
        ]

        // 40 points a frame: a steady trackpad scroll, a row or two new on each step.
        for region in regions {
            fixture.scroll(toOriginY: region.originY)
            var steps: [Duration] = []
            var originY = region.originY
            for _ in 0 ..< 60 {
                originY += 40
                steps.append(Self.measure { fixture.scroll(toOriginY: originY) })
            }
            Self.report("scroll 40 pt, \(region.name)", variant: variant, rowCount: rowCount, durations: steps)
        }

        // A page a frame: a fast flick, every row on screen new on each step.
        let middleOriginY = regions[1].originY
        fixture.scroll(toOriginY: middleOriginY)
        var pageSteps: [Duration] = []
        for pageIndex in 1 ... 30 {
            let originY = middleOriginY + visibleHeight * CGFloat(pageIndex)
            pageSteps.append(Self.measure { fixture.scroll(toOriginY: originY) })
        }
        Self.report("scroll a page, middle", variant: variant, rowCount: rowCount, durations: pageSteps)

        // Jumps across the whole list: dragging the scroller's knob.
        var jumps: [Duration] = []
        for jumpIndex in 0 ..< 20 {
            let originY = (documentHeight - visibleHeight) * CGFloat(jumpIndex) / 19
            jumps.append(Self.measure { fixture.scroll(toOriginY: originY) })
        }
        Self.report("scroll jump", variant: variant, rowCount: rowCount, durations: jumps)

        #expect(fixture.outlineView.numberOfRows >= rowCount)
    }

    @Test("typing in the filter field", arguments: Variant.allCases, rowCounts)
    func typingInTheFilterField(variant: Variant, rowCount: Int) {
        Self.withIconRendering(.live) { measureTypingInTheFilterField(variant: variant, rowCount: rowCount) }
    }

    private func measureTypingInTheFilterField(variant: Variant, rowCount: Int) {
        let fixture = Fixture(variant: variant, rowCount: rowCount)
        defer { fixture.tearDown() }
        fixture.apply(fixture.allSections)
        fixture.layoutAndDisplay()

        // Each keystroke narrows the list, then the deletions widen it again. The view model keeps
        // its cell view models across filters, so every list is made of the same objects.
        let fractionsKept = [0.6, 0.2, 0.05, 0.01, 0.05, 0.2, 0.6]
        let filteredSections = fractionsKept.map { fixture.sections(keepingFraction: $0) }

        // As the view controller does it: the sections adapter reloads on the new sections, and
        // the view controller leaves `didChangeFiltering` to the flat list.
        fixture.outlineView.beginFiltering()
        var keystrokes: [Duration] = []
        for sections in filteredSections {
            keystrokes.append(Self.measure {
                fixture.apply(sections)
                fixture.layoutAndDisplay()
            })
        }
        let clearing = Self.measure {
            fixture.outlineView.endFiltering()
            fixture.apply(fixture.allSections)
            fixture.layoutAndDisplay()
        }
        Self.report("filter keystroke", variant: variant, rowCount: rowCount, durations: keystrokes)
        Self.report("filter cleared", variant: variant, rowCount: rowCount, durations: [clearing])

        // For comparison, the second reload the view controller made on `didChangeFiltering`
        // before proposal `sidebar-outline-refresh-performance` left it to the flat list.
        fixture.outlineView.beginFiltering()
        var keystrokesWithASecondReload: [Duration] = []
        for sections in filteredSections {
            keystrokesWithASecondReload.append(Self.measure {
                fixture.apply(sections)
                fixture.outlineView.reloadData()
                fixture.layoutAndDisplay()
            })
        }
        let clearingWithASecondReload = Self.measure {
            fixture.outlineView.endFiltering()
            fixture.apply(fixture.allSections)
            fixture.outlineView.reloadData()
            fixture.layoutAndDisplay()
        }
        Self.report("filter keystroke, with a second reload", variant: variant, rowCount: rowCount, durations: keystrokesWithASecondReload)
        Self.report("filter cleared, with a second reload", variant: variant, rowCount: rowCount, durations: [clearingWithASecondReload])

        #expect(fixture.outlineView.numberOfRows >= rowCount)
    }

    @Test("expanding and collapsing a type with nested types", arguments: Variant.allCases, rowCounts)
    func expandingAndCollapsing(variant: Variant, rowCount: Int) throws {
        try Self.withIconRendering(.live) { try measureExpandingAndCollapsing(variant: variant, rowCount: rowCount) }
    }

    private func measureExpandingAndCollapsing(variant: Variant, rowCount: Int) throws {
        let fixture = Fixture(variant: variant, rowCount: rowCount)
        defer { fixture.tearDown() }
        fixture.apply(fixture.allSections)
        fixture.layoutAndDisplay()

        // Only the Swift sections have nested types; they start at about two thirds of the list.
        let regions: [(name: String, fractionOfRows: Double)] = [("first Swift section", 0.66), ("later Swift section", 0.85)]
        for region in regions {
            let nodes = fixture.collapsedNodesWithNestedTypes(startingAtFractionOfRows: region.fractionOfRows, count: 10)
            try #require(nodes.count == 10)
            var expanding: [Duration] = []
            var collapsing: [Duration] = []
            for node in nodes {
                fixture.bringIntoView(node)
                expanding.append(Self.measure {
                    fixture.outlineView.expandItem(node)
                    fixture.layoutAndDisplay()
                })
                collapsing.append(Self.measure {
                    fixture.outlineView.collapseItem(node)
                    fixture.layoutAndDisplay()
                })
            }
            Self.report("expand, \(region.name)", variant: variant, rowCount: rowCount, durations: expanding)
            Self.report("collapse, \(region.name)", variant: variant, rowCount: rowCount, durations: collapsing)
        }
    }

    /// Where the sidebar's cell spends its time: the same list and steps with each kind of cell, each
    /// of which leaves out or changes one part of the sidebar's. Scrolling does not depend on the
    /// row count, so one size is enough.
    @Test("what each part of the sidebar's cell costs", arguments: CellKind.allCases)
    func cellCost(cellKind: CellKind) {
        let iconRendering: IconRendering = switch cellKind {
        case .blankIcons: .blank
        case .bitmapIcons: .bitmap
        default: .live
        }
        Self.withIconRendering(iconRendering) { measureCellCost(cellKind: cellKind) }
    }

    private func measureCellCost(cellKind: CellKind) {
        let rowCount = 2_000
        let fixture = Fixture(variant: .sidebar, rowCount: rowCount, cellKind: cellKind)
        defer { fixture.tearDown() }
        fixture.apply(fixture.allSections)
        fixture.layoutAndDisplay()
        let configuration = "cell \(cellKind.rawValue)"

        let documentHeight = fixture.outlineView.bounds.height
        let visibleHeight = fixture.scrollView.contentView.bounds.height
        var pageSteps: [Duration] = []
        for pageIndex in 1 ... 30 {
            let originY = visibleHeight * CGFloat(pageIndex)
            pageSteps.append(Self.measure { fixture.scroll(toOriginY: originY) })
        }
        Self.report("scroll a page", configuration: configuration, rowCount: rowCount, durations: pageSteps)

        var jumps: [Duration] = []
        for jumpIndex in 0 ..< 20 {
            let originY = (documentHeight - visibleHeight) * CGFloat(jumpIndex) / 19
            jumps.append(Self.measure { fixture.scroll(toOriginY: originY) })
        }
        Self.report("scroll jump", configuration: configuration, rowCount: rowCount, durations: jumps)

        var reloading: [Duration] = []
        for _ in 0 ..< 5 {
            reloading.append(Self.measure {
                fixture.apply(fixture.allSections)
                fixture.layoutAndDisplay()
            })
        }
        Self.report("reload", configuration: configuration, rowCount: rowCount, durations: reloading)

        #expect(fixture.outlineView.numberOfRows >= rowCount)
    }

    /// How many cells each operation builds and binds, against the rows it shows: a step that builds
    /// many more cells than there are rows on screen builds some of them more than once.
    @Test("cells built per operation", arguments: rowCounts)
    func cellsBuiltPerOperation(rowCount: Int) throws {
        try Self.withIconRendering(.live) { try countCellsBuiltPerOperation(rowCount: rowCount) }
    }

    private func countCellsBuiltPerOperation(rowCount: Int) throws {
        let fixture = Fixture(variant: .sidebar, rowCount: rowCount)
        defer { fixture.tearDown() }

        Self.countCellBuilds("load", in: fixture, rowCount: rowCount) {
            fixture.apply(fixture.allSections)
        }
        Self.countCellBuilds("reload through the adapter", in: fixture, rowCount: rowCount) {
            fixture.apply(fixture.allSections)
        }
        Self.countCellBuilds("reloadData alone", in: fixture, rowCount: rowCount) {
            fixture.outlineView.reloadData()
        }
        let visibleHeight = fixture.scrollView.contentView.bounds.height
        Self.countCellBuilds("scroll a page", in: fixture, rowCount: rowCount) {
            fixture.scroll(toOriginY: visibleHeight * 3)
        }
        fixture.scroll(toOriginY: 0)

        fixture.outlineView.beginFiltering()
        for fraction in [0.6, 0.05] {
            let sections = fixture.sections(keepingFraction: fraction)
            Self.countCellBuilds("filter keystroke keeping \(fraction)", in: fixture, rowCount: rowCount) {
                fixture.apply(sections)
            }
        }
        Self.countCellBuilds("filter cleared", in: fixture, rowCount: rowCount) {
            fixture.outlineView.endFiltering()
            fixture.apply(fixture.allSections)
        }

        let node = try #require(fixture.collapsedNodesWithNestedTypes(startingAtFractionOfRows: 0.66, count: 1).first)
        fixture.bringIntoView(node)
        Self.countCellBuilds("expand", in: fixture, rowCount: rowCount) {
            fixture.outlineView.expandItem(node)
        }
    }

    /// A filter keystroke in its parts: the adapter's reload with the expansion that follows it,
    /// and the layout and display at the end of the run loop turn, which builds the cells. The
    /// second reload the view controller made before proposal `sidebar-outline-refresh-performance`
    /// is measured on its own, for comparison.
    @Test("where a filter keystroke spends its time", arguments: rowCounts)
    func filterKeystrokeParts(rowCount: Int) {
        Self.withIconRendering(.live) { measureFilterKeystrokeParts(rowCount: rowCount) }
    }

    private func measureFilterKeystrokeParts(rowCount: Int) {
        let fixture = Fixture(variant: .sidebar, rowCount: rowCount)
        defer { fixture.tearDown() }
        fixture.apply(fixture.allSections)
        fixture.layoutAndDisplay()

        fixture.outlineView.beginFiltering()
        var adapterReloads: [Duration] = []
        var viewControllerReloads: [Duration] = []
        var layoutsAndDisplays: [Duration] = []
        for fraction in [0.6, 0.2, 0.05, 0.01, 0.05, 0.2, 0.6] {
            let sections = fixture.sections(keepingFraction: fraction)
            adapterReloads.append(Self.measure { fixture.apply(sections) })
            viewControllerReloads.append(Self.measure { fixture.outlineView.reloadData() })
            layoutsAndDisplays.append(Self.measure { fixture.layoutAndDisplay() })
        }
        Self.report("filter keystroke part: adapter reload and expansion", variant: .sidebar, rowCount: rowCount, durations: adapterReloads)
        Self.report("filter keystroke part: a second reload, no longer made", variant: .sidebar, rowCount: rowCount, durations: viewControllerReloads)
        Self.report("filter keystroke part: layout and display", variant: .sidebar, rowCount: rowCount, durations: layoutsAndDisplays)
        #expect(fixture.outlineView.numberOfRows > 0)
    }

    // MARK: - Measuring

    /// What draws the objects' icons. A test gets blank images by default — the test value of
    /// `runtimeObjectIconRendering` — while the app draws them with `NSIcon`.
    enum IconRendering {
        case live
        case blank
        case bitmap
    }

    private static func withIconRendering<Result>(_ iconRendering: IconRendering, _ body: () throws -> Result) rethrows -> Result {
        try withDependencies {
            switch iconRendering {
            case .live:
                $0.runtimeObjectIconRendering = NSIconRuntimeObjectIconRenderer()
            case .blank:
                $0.runtimeObjectIconRendering = BlankRuntimeObjectIconRenderer()
            case .bitmap:
                $0.runtimeObjectIconRendering = BitmapRuntimeObjectIconRenderer()
            }
        } operation: {
            try body()
        }
    }

    private static func measure(_ work: () -> Void) -> Duration {
        let start = ContinuousClock.now
        work()
        return ContinuousClock.now - start
    }

    private static func countCellBuilds(_ operation: String, in fixture: Fixture, rowCount: Int, _ work: () -> Void) {
        fixture.buildCounter.reset()
        work()
        fixture.layoutAndDisplay()
        let visibleRowCount = fixture.outlineView.rows(in: fixture.outlineView.visibleRect).length
        let columns = [
            "cells built",
            operation,
            "rows \(rowCount)",
            "cells \(fixture.buildCounter.cellBuildCount)",
            "new cells \(fixture.buildCounter.cellCreationCount)",
            "cell layout passes \(fixture.buildCounter.cellLayoutCount)",
            "section headers \(fixture.buildCounter.sectionHeaderBuildCount)",
            "rows on screen \(visibleRowCount)",
        ]
        print("[SIDEBAR-OUTLINE-BENCHMARK] " + columns.joined(separator: " | "))
    }

    private static let frameBudgetInMilliseconds = 1_000.0 / 120

    private static func report(_ measurement: String, variant: Variant, rowCount: Int, durations: [Duration]) {
        report(measurement, configuration: variant.rawValue, rowCount: rowCount, durations: durations)
    }

    private static func report(_ measurement: String, configuration: String, rowCount: Int, durations: [Duration]) {
        let milliseconds = durations.map(\.benchmarkMilliseconds).sorted()
        guard let maximum = milliseconds.last else { return }
        let median = milliseconds[milliseconds.count / 2]
        let ninetiethPercentile = milliseconds[max(0, Int((Double(milliseconds.count) * 0.9).rounded(.up)) - 1)]
        let overBudgetCount = milliseconds.filter { $0 > frameBudgetInMilliseconds }.count
        let columns = [
            measurement,
            configuration,
            "rows \(rowCount)",
            "median \(format(median)) ms",
            "p90 \(format(ninetiethPercentile)) ms",
            "max \(format(maximum)) ms",
            "over 8.3 ms \(overBudgetCount)/\(milliseconds.count)",
        ]
        print("[SIDEBAR-OUTLINE-BENCHMARK] " + columns.joined(separator: " | "))
    }

    private static func format(_ milliseconds: Double) -> String {
        String(format: "%.2f", milliseconds)
    }
}

// MARK: - Variants

extension SidebarOutlinePerformanceTests {
    enum Variant: String, CaseIterable, Sendable, CustomTestStringConvertible {
        /// What the app runs.
        case sidebar
        /// The same outline, data and cells, driven by a data source and delegate of its own
        /// instead of RxAppKit's sections adapter and delegate proxies.
        case withoutRxAppKit
        /// One label per row, set directly, instead of the sidebar's cell and its Rx binding.
        case minimalCell
        /// Group rows that scroll away with their section instead of floating at the top.
        case groupRowsNotFloating
        /// AppKit's row height estimation left on, which `StatefulOutlineView` turns off.
        case rowHeightEstimation
        /// Section headers at AppKit's own height, with a delegate that is not asked for the height
        /// of every row.
        case standardSectionHeaders

        var testDescription: String { rawValue }
    }

    /// The cell a fixture's rows get. Each kind but `minimal` and `manualLayout` is the sidebar's
    /// cell with one part left out or done differently.
    enum CellKind: String, CaseIterable, Sendable, CustomTestStringConvertible {
        /// A copy of the sidebar's `RuntimeObjectCellView` as it was before proposal
        /// `sidebar-scrolling-new-row-cost`: nested stack views and Auto Layout.
        case sidebar
        /// One label, set directly.
        case minimal
        /// Without the five tooltips each binding sets.
        case withoutTooltips
        /// The appearance applied once, without observing its later changes.
        case withoutRxBinding
        /// The title set as a plain string instead of the attributed one `RowText` makes.
        case plainTitle
        /// No icons set on the image views.
        case withoutIcons
        /// The same icons, title and binding, laid out by frame in `layout()` instead of through
        /// nested stack views and Auto Layout.
        case manualLayout
        /// The sidebar's cell with the blank icons a test gets unless it asks for the live ones.
        case blankIcons
        /// The sidebar's cell with the live icons drawn once into a bitmap each.
        case bitmapIcons

        var testDescription: String { rawValue }
    }

    /// The live icons, each drawn once into a bitmap at two pixels a point, the way a cache of
    /// rendered icons would hold them: an image view shows a bitmap without drawing anything. Drawn
    /// in the appearance current when first asked for, so it does not follow a change of appearance.
    final class BitmapRuntimeObjectIconRenderer: RuntimeObjectIconRendering {
        private static let pixelsPerPoint: CGFloat = 2

        private let liveRenderer = NSIconRuntimeObjectIconRenderer()

        private let imageCache = RuntimeObjectIconImageCache()

        func image(for glyph: RuntimeObjectIcon.Glyph) -> NSImage {
            imageCache.image(for: glyph) { [liveRenderer] glyph in
                let liveImage = liveRenderer.image(for: glyph)
                let pointSize = liveImage.size
                guard let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: Int(pointSize.width * Self.pixelsPerPoint),
                    pixelsHigh: Int(pointSize.height * Self.pixelsPerPoint),
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                ), let bitmapContext = NSGraphicsContext(bitmapImageRep: bitmap) else {
                    return liveImage
                }
                bitmap.size = pointSize
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = bitmapContext
                liveImage.draw(in: NSRect(origin: .zero, size: pointSize))
                NSGraphicsContext.restoreGraphicsState()
                let bitmapImage = NSImage(size: pointSize)
                bitmapImage.addRepresentation(bitmap)
                return bitmapImage
            }
        }
    }

    /// Counts the views the fixture's providers build, reset before each counted operation: how
    /// often a cell was asked for, how many of those were new instances rather than reused ones,
    /// and how many layout passes the sidebar's cells ran.
    final class BuildCounter {
        private(set) var cellBuildCount = 0
        private(set) var cellCreationCount = 0
        private(set) var cellLayoutCount = 0
        private(set) var sectionHeaderBuildCount = 0

        func countCellBuild() { cellBuildCount += 1 }

        func countCellCreation() { cellCreationCount += 1 }

        func countCellLayout() { cellLayoutCount += 1 }

        func countSectionHeaderBuild() { sectionHeaderBuildCount += 1 }

        func reset() {
            cellBuildCount = 0
            cellCreationCount = 0
            cellLayoutCount = 0
            sectionHeaderBuildCount = 0
        }
    }
}

// MARK: - Fixture

extension SidebarOutlinePerformanceTests {
    @MainActor
    final class Fixture {
        let window: NSWindow
        let scrollView: ScrollView
        let outlineView: StatefulOutlineView
        let allSections: [SidebarRuntimeObjectSection]
        let buildCounter = BuildCounter()

        private let allNodes: [SidebarRuntimeObjectCellViewModel]
        private let sectionsRelay = BehaviorRelay<[SidebarRuntimeObjectSection]>(value: [])
        private let tagClickedRelay = PublishRelay<SidebarRuntimeObjectViewModel.TagClick>()
        private let forwardDelegate: ForwardDelegate
        private var dataSourceWithoutRxAppKit: SectionsDataSource?
        private let disposeBag = DisposeBag()

        init(variant: Variant, rowCount: Int, cellKind: CellKind = .sidebar) {
            forwardDelegate = variant == .standardSectionHeaders ? ForwardDelegate() : SectionHeaderHeightDelegate()
            allNodes = Self.makeNodes(rowCount: rowCount)
            allSections = SidebarRuntimeObjectViewModel.makeSections(from: allNodes)

            let (scrollView, outlineView): (ScrollView, SectionedOutlineView) = SectionedOutlineView.scrollableSingleColumnOutlineView()
            self.scrollView = scrollView
            self.outlineView = outlineView
            // The style the sidebar's outline takes on inside the sidebar.
            outlineView.style = .sourceList
            outlineView.preservesSelectedItemAcrossReloads = true
            outlineView.sectionHeaderHeight = variant == .standardSectionHeaders ? nil : 22
            outlineView.floatsGroupRows = variant != .groupRowsNotFloating
            scrollView.autohidesScrollers = true
            scrollView.hidesVisualEffectView = true
            scrollView.frame = NSRect(x: 0, y: 0, width: 280, height: 900)

            window = NSWindow(
                contentRect: NSRect(x: -6000, y: -6000, width: 280, height: 900),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = scrollView
            window.orderFrontRegardless()

            let effectiveCellKind: CellKind = variant == .minimalCell ? .minimal : cellKind
            let tagClickedRelay = tagClickedRelay
            let buildCounter = buildCounter
            let cellProvider: (NSOutlineView, SidebarRuntimeObjectCellViewModel) -> NSView? = { outlineView, cellViewModel in
                buildCounter.countCellBuild()
                switch effectiveCellKind {
                case .minimal:
                    let cellView = outlineView.box.makeView(ofClass: MinimalCellView.self)
                    cellView.titleLabel.stringValue = cellViewModel.runtimeObject.displayName
                    return cellView
                case .manualLayout:
                    let cellView = outlineView.box.makeView(ofClass: ManualLayoutCellView.self)
                    cellView.bind(to: cellViewModel)
                    return cellView
                case .sidebar, .withoutTooltips, .withoutRxBinding, .plainTitle, .withoutIcons, .blankIcons, .bitmapIcons:
                    // As `SidebarRuntimeObjectViewController`'s cell provider does.
                    let cellView = outlineView.box.makeView(ofClass: SidebarCellView.self, viewBuilder: {
                        buildCounter.countCellCreation()
                        return SidebarCellView(cellKind: effectiveCellKind, buildCounter: buildCounter)
                    })
                    cellView.bind(to: cellViewModel)
                    cellView.tagClickHandler = { tagIdentifier in
                        tagClickedRelay.accept(SidebarRuntimeObjectViewModel.TagClick(cellViewModel: cellViewModel, tagIdentifier: tagIdentifier))
                    }
                    return cellView
                }
            }
            let sectionHeaderProvider: (NSOutlineView, SidebarRuntimeObjectSection) -> NSView? = { outlineView, section in
                buildCounter.countSectionHeaderBuild()
                let headerView = outlineView.box.makeView(ofClass: SectionHeaderView.self)
                headerView.configure(title: section.title)
                return headerView
            }
            let rowViewProvider: (NSOutlineView) -> NSTableRowView? = { outlineView in
                outlineView.box.makeView(ofClass: SidebarRowView.self)
            }

            if variant == .withoutRxAppKit {
                let dataSource = SectionsDataSource(
                    sectionHeaderProvider: sectionHeaderProvider,
                    cellProvider: cellProvider,
                    rowViewProvider: rowViewProvider
                )
                dataSourceWithoutRxAppKit = dataSource
                outlineView.dataSource = dataSource
                outlineView.delegate = dataSource
            } else {
                let sectionsSource = sectionsRelay.asObservable().map { sections in
                    sections.map { ArraySection(model: $0, elements: $0.objects) }
                }
                let rxSectionHeaderProvider: Reactive<NSOutlineView>.OutlineSectionHeaderViewProvider<SidebarRuntimeObjectSection> = { outlineView, _, section in
                    sectionHeaderProvider(outlineView, section)
                }
                let rxCellProvider: Reactive<NSOutlineView>.OutlineCellViewProvider<SidebarRuntimeObjectCellViewModel> = { outlineView, _, cellViewModel in
                    cellProvider(outlineView, cellViewModel)
                }
                let rxRowViewProvider: Reactive<NSOutlineView>.OutlineRowViewProvider<SidebarRuntimeObjectCellViewModel> = { outlineView, _ in
                    rowViewProvider(outlineView)
                }
                outlineView.rx.sections(source: sectionsSource)(rxSectionHeaderProvider, rxCellProvider, rxRowViewProvider).disposed(by: disposeBag)
                outlineView.rx.shouldSelectItem { _, item, _, _ in
                    !(item is SidebarRuntimeObjectSection)
                }
                .disposed(by: disposeBag)
                outlineView.rx.setDelegate(forwardDelegate).disposed(by: disposeBag)
            }

            if variant == .rowHeightEstimation {
                // After the last change of delegate, before any row is shown.
                outlineView.box.estimatesRowHeights = true
            }

            layoutAndDisplay()
        }

        func tearDown() {
            window.orderOut(nil)
        }

        /// What the view model's `filteredNodes` delivering `sections` comes to.
        func apply(_ sections: [SidebarRuntimeObjectSection]) {
            if let dataSourceWithoutRxAppKit {
                dataSourceWithoutRxAppKit.apply(sections, to: outlineView)
            } else {
                sectionsRelay.accept(sections)
            }
        }

        /// Every n-th object of the list, spread over all its sections.
        func sections(keepingFraction fraction: Double) -> [SidebarRuntimeObjectSection] {
            let stride = max(1, Int((1 / fraction).rounded()))
            let keptNodes = allNodes.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
            return SidebarRuntimeObjectViewModel.makeSections(from: keptNodes)
        }

        func scroll(toOriginY originY: CGFloat) {
            let clipView = scrollView.contentView
            clipView.scroll(to: NSPoint(x: 0, y: originY))
            scrollView.reflectScrolledClipView(clipView)
            layoutAndDisplay()
        }

        func bringIntoView(_ node: SidebarRuntimeObjectCellViewModel) {
            outlineView.scrollRowToVisible(outlineView.row(forItem: node))
            layoutAndDisplay()
        }

        /// What the window does at the end of a run loop turn.
        func layoutAndDisplay() {
            outlineView.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        func collapsedNodesWithNestedTypes(startingAtFractionOfRows fraction: Double, count: Int) -> [SidebarRuntimeObjectCellViewModel] {
            var nodes: [SidebarRuntimeObjectCellViewModel] = []
            var row = Int(Double(outlineView.numberOfRows) * fraction)
            while row < outlineView.numberOfRows, nodes.count < count {
                if let node = outlineView.item(atRow: row) as? SidebarRuntimeObjectCellViewModel,
                   !node.children.isEmpty,
                   !outlineView.isItemExpanded(node) {
                    nodes.append(node)
                }
                row += 1
            }
            return nodes
        }

        /// The kinds of an image's list in about the proportions of a large framework: two large
        /// Objective-C sections, then Swift ones in which every tenth type has four nested types
        /// and every seventh is generic.
        private static let kindShares: [(kind: RuntimeObjectKind, share: Double, isSwiftType: Bool)] = [
            (.objc(.type(.class)), 0.45, false),
            (.objc(.type(.protocol)), 0.15, false),
            (.objc(.category(.class)), 0.05, false),
            (.swift(.type(.struct)), 0.12, true),
            (.swift(.type(.class)), 0.08, true),
            (.swift(.type(.enum)), 0.07, true),
            (.swift(.type(.protocol)), 0.05, false),
            (.swift(.extension(.struct)), 0.03, false),
        ]

        private static let imagePath = "/System/Library/Frameworks/BenchmarkKit.framework/BenchmarkKit"

        private static func makeNodes(rowCount: Int) -> [SidebarRuntimeObjectCellViewModel] {
            var runtimeObjects: [RuntimeObject] = []
            for (kindIndex, entry) in kindShares.enumerated() {
                let isLastKind = kindIndex == kindShares.count - 1
                let objectCount = isLastKind ? rowCount - runtimeObjects.count : Int((Double(rowCount) * entry.share).rounded())
                for objectIndex in 0 ..< objectCount {
                    let name = String(format: "BenchmarkKind%02dType%06dController", kindIndex, objectIndex)
                    let nestedTypes: [RuntimeObject] = entry.isSwiftType && objectIndex % 10 == 0
                        ? (0 ..< 4).map { nestedIndex in
                            RuntimeObject(
                                name: "\(name).Nested\(nestedIndex)",
                                displayName: "Nested\(nestedIndex)",
                                kind: .swift(.type(.struct)),
                                imagePath: imagePath,
                                children: []
                            )
                        }
                        : []
                    let properties: RuntimeObject.Properties = entry.isSwiftType && objectIndex % 7 == 0 ? .isGeneric : []
                    runtimeObjects.append(RuntimeObject(
                        name: name,
                        displayName: name,
                        kind: entry.kind,
                        imagePath: imagePath,
                        children: nestedTypes,
                        properties: properties
                    ))
                }
            }
            return runtimeObjects.map { SidebarRuntimeObjectCellViewModel(runtimeObject: $0) }
        }
    }

    /// Stands in for the sidebar view controller, which the delegate proxy forwards to.
    class ForwardDelegate: NSObject, NSOutlineViewDelegate {
        func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
            (item as? SidebarRuntimeObjectCellViewModel)?.appearance.title.string
        }
    }

    /// As `SidebarRuntimeObjectListViewController` does, which leaves room under a section's title.
    final class SectionHeaderHeightDelegate: ForwardDelegate {
        @objc func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            item is SidebarRuntimeObjectCellViewModel ? outlineView.rowHeight : 27
        }
    }

    /// RxAppKit's sections adapter without RxAppKit: the same items and the same lookups, set
    /// straight as the outline's data source and delegate.
    @MainActor
    final class SectionsDataSource: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        private let sectionHeaderProvider: (NSOutlineView, SidebarRuntimeObjectSection) -> NSView?
        private let cellProvider: (NSOutlineView, SidebarRuntimeObjectCellViewModel) -> NSView?
        private let rowViewProvider: (NSOutlineView) -> NSTableRowView?
        private var sections: [SidebarRuntimeObjectSection] = []
        private var objectsBySection: [SidebarRuntimeObjectSection: [SidebarRuntimeObjectCellViewModel]] = [:]

        init(
            sectionHeaderProvider: @escaping (NSOutlineView, SidebarRuntimeObjectSection) -> NSView?,
            cellProvider: @escaping (NSOutlineView, SidebarRuntimeObjectCellViewModel) -> NSView?,
            rowViewProvider: @escaping (NSOutlineView) -> NSTableRowView?
        ) {
            self.sectionHeaderProvider = sectionHeaderProvider
            self.cellProvider = cellProvider
            self.rowViewProvider = rowViewProvider
        }

        func apply(_ newSections: [SidebarRuntimeObjectSection], to outlineView: NSOutlineView) {
            sections = newSections
            objectsBySection = Dictionary(newSections.map { ($0, $0.objects) }, uniquingKeysWith: { first, _ in first })
            outlineView.reloadData()
            for section in newSections {
                outlineView.expandItem(section)
            }
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            switch item {
            case .none:
                return sections.count
            case let section as SidebarRuntimeObjectSection:
                return objectsBySection[section]?.count ?? 0
            case let node as SidebarRuntimeObjectCellViewModel:
                return node.children.count
            default:
                return 0
            }
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            switch item {
            case .none:
                return sections[index]
            case let section as SidebarRuntimeObjectSection:
                return objectsBySection[section]?[index] ?? NSNull()
            case let node as SidebarRuntimeObjectCellViewModel:
                return node.children[index]
            default:
                return NSNull()
            }
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            switch item {
            case let section as SidebarRuntimeObjectSection:
                return objectsBySection[section]?.isEmpty == false
            case let node as SidebarRuntimeObjectCellViewModel:
                return !node.children.isEmpty
            default:
                return false
            }
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            switch item {
            case let section as SidebarRuntimeObjectSection:
                return sectionHeaderProvider(outlineView, section)
            case let node as SidebarRuntimeObjectCellViewModel:
                return cellProvider(outlineView, node)
            default:
                return nil
            }
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            item is SidebarRuntimeObjectCellViewModel ? rowViewProvider(outlineView) : nil
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            item is SidebarRuntimeObjectSection
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            !(item is SidebarRuntimeObjectSection)
        }

        func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
            (item as? SidebarRuntimeObjectCellViewModel)?.appearance.title.string
        }
    }
}

// MARK: - Views

extension SidebarOutlinePerformanceTests {
    /// A copy of `RuntimeObjectCellView` — layout, `bind(to:)` and `apply(_:)` — which lives in the
    /// app target. Keep the two alike, or the numbers stop describing the app. A `cellKind` other
    /// than `.sidebar` leaves out the one part it names.
    final class SidebarCellView: TableCellView {
        private let cellKind: CellKind

        private let buildCounter: BuildCounter

        init(cellKind: CellKind, buildCounter: BuildCounter) {
            self.cellKind = cellKind
            self.buildCounter = buildCounter
            super.init(frame: .zero)
        }

        override func layout() {
            buildCounter.countCellLayout()
            super.layout()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private let primaryIconImageView = ImageView()

        private let secondaryIconImageView = ImageView()

        private let tertiaryIconImageView = ImageView()

        private let titleLabel = Label()

        private let subtitleLabel = Label()

        private let tagStackView = HStackView(spacing: 4) {}

        private var tagButtons: [TagButton] = []

        private var appliedTags: [RuntimeObjectCellTag] = []

        private var tagButtonDisposeBag = DisposeBag()

        private let tagClickedRelay = PublishRelay<RuntimeObjectCellTag.Identifier>()

        private lazy var tagClickForwarding: Disposable = tagClickedRelay.asSignal().emitOnNext { [weak self] tagIdentifier in
            guard let self else { return }
            tagClickHandler?(tagIdentifier)
        }

        /// As the app's cell: set on every bind by the cell provider.
        var tagClickHandler: ((RuntimeObjectCellTag.Identifier) -> Void)? {
            didSet { _ = tagClickForwarding }
        }

        private lazy var textStackView = VStackView(distribution: .fill, alignment: .leading, spacing: 2) {
            titleLabel
                .box
                .contentCompressionResistance(h: .defaultLow)
            subtitleLabel
                .box
                .contentCompressionResistance(h: .defaultLow)
        }

        private lazy var contentStackView = HStackView(distribution: .fill, spacing: 6) {
            primaryIconImageView
                .box
                .contentHugging(h: .required)
                .box
                .contentCompressionResistance(h: .required)
            secondaryIconImageView
                .box
                .contentHugging(h: .required)
                .box
                .contentCompressionResistance(h: .required)
            tertiaryIconImageView
                .box
                .contentHugging(h: .required)
                .box
                .contentCompressionResistance(h: .required)
            textStackView
                .box
                .contentHugging(h: .defaultLow)
                .box
                .contentCompressionResistance(h: .defaultLow)
            tagStackView
                .box
                .hugging(h: NSLayoutConstraint.Priority.defaultHigh.rawValue)
        }

        override func setup() {
            super.setup()

            addSubview(contentStackView)

            contentStackView.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }

            primaryIconImageView.contentTintColor = .controlAccentColor

            for imageView in [secondaryIconImageView, tertiaryIconImageView] {
                imageView.contentTintColor = .controlAccentColor
                imageView.isHidden = true
            }

            titleLabel.alignment = .left
            titleLabel.maximumNumberOfLines = 1

            subtitleLabel.alignment = .left
            subtitleLabel.maximumNumberOfLines = 1
            subtitleLabel.isHidden = true

            tagStackView.isHidden = true
        }

        /// The row shown, which stops telling this cell of its changes once the cell shows another,
        /// as the app's cell does.
        private weak var boundViewModel: SidebarRuntimeObjectCellViewModel?

        func bind(to viewModel: SidebarRuntimeObjectCellViewModel) {
            boundViewModel?.appearanceObserver.stopObserving(by: self)
            boundViewModel = viewModel
            apply(viewModel.appearance)
            if cellKind == .withoutRxBinding {
                return
            }
            viewModel.appearanceObserver.observe(by: self) { [weak self] appearance in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.apply(appearance)
                }
            }
        }

        private func apply(_ appearance: RuntimeObjectCellAppearance) {
            let showsIcons = cellKind != .withoutIcons
            let setsTooltips = cellKind != .withoutTooltips

            primaryIconImageView.image = showsIcons ? appearance.primaryIcon?.image : nil
            if setsTooltips {
                primaryIconImageView.toolTip = appearance.primaryTooltip
            }

            secondaryIconImageView.image = showsIcons ? appearance.secondaryIcon?.image : nil
            if setsTooltips {
                secondaryIconImageView.toolTip = appearance.secondaryTooltip
            }
            secondaryIconImageView.isHidden = appearance.secondaryIcon == nil

            tertiaryIconImageView.image = showsIcons ? appearance.tertiaryIcon?.image : nil
            if setsTooltips {
                tertiaryIconImageView.toolTip = appearance.tertiaryTooltip
            }
            tertiaryIconImageView.isHidden = appearance.tertiaryIcon == nil

            if cellKind == .plainTitle {
                titleLabel.stringValue = appearance.title.string
            } else {
                titleLabel.attributedStringValue = appearance.title.attributedString(in: .list)
            }

            subtitleLabel.attributedStringValue = appearance.subtitle?.attributedString(in: .list) ?? NSAttributedString()
            subtitleLabel.isHidden = appearance.subtitle == nil

            apply(appearance.tags)
        }

        private func apply(_ tags: [RuntimeObjectCellTag]) {
            guard tags != appliedTags else { return }
            appliedTags = tags
            tagButtonDisposeBag = DisposeBag()
            while tagButtons.count < tags.count {
                tagButtons.append(TagButton())
            }
            let shownTagButtons = Array(tagButtons.prefix(tags.count))
            for (tagButton, tag) in zip(shownTagButtons, tags) {
                tagButton.title = tag.title
                tagButton.toolTip = tag.toolTip
                tagButton.isClickable = tag.isClickable
                tagButton.rx.click
                    .asSignal()
                    .map { tag.identifier }
                    .emit(to: tagClickedRelay)
                    .disposed(by: tagButtonDisposeBag)
            }
            tagStackView.setViews(shownTagButtons, in: .leading)
            tagStackView.isHidden = tags.isEmpty
        }
    }

    /// The sidebar cell's icons, title, tooltips and binding, laid out by frame: no stack view and
    /// no constraint, so no Auto Layout pass for the cell's content.
    final class ManualLayoutCellView: TableCellView {
        private static let iconSpacing: CGFloat = 6

        private let iconImageViews = [ImageView(), ImageView(), ImageView()]

        private let titleLabel = Label()

        override func setup() {
            super.setup()
            for imageView in iconImageViews {
                imageView.translatesAutoresizingMaskIntoConstraints = true
                imageView.contentTintColor = .controlAccentColor
                addSubview(imageView)
            }
            titleLabel.translatesAutoresizingMaskIntoConstraints = true
            titleLabel.alignment = .left
            titleLabel.maximumNumberOfLines = 1
            titleLabel.lineBreakMode = .byTruncatingTail
            addSubview(titleLabel)
        }

        /// The row shown, as in the cell above.
        private weak var boundViewModel: SidebarRuntimeObjectCellViewModel?

        func bind(to viewModel: SidebarRuntimeObjectCellViewModel) {
            boundViewModel?.appearanceObserver.stopObserving(by: self)
            boundViewModel = viewModel
            apply(viewModel.appearance)
            viewModel.appearanceObserver.observe(by: self) { [weak self] appearance in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.apply(appearance)
                }
            }
        }

        private func apply(_ appearance: RuntimeObjectCellAppearance) {
            let icons = [appearance.primaryIcon, appearance.secondaryIcon, appearance.tertiaryIcon]
            let tooltips = [appearance.primaryTooltip, appearance.secondaryTooltip, appearance.tertiaryTooltip]
            for (imageView, (icon, tooltip)) in zip(iconImageViews, zip(icons, tooltips)) {
                imageView.image = icon?.image
                imageView.toolTip = tooltip
                imageView.isHidden = icon == nil
            }
            titleLabel.attributedStringValue = appearance.title.attributedString(in: .list)
            needsLayout = true
        }

        override func layout() {
            super.layout()
            var leadingX: CGFloat = 0
            for imageView in iconImageViews where !imageView.isHidden {
                let imageSize = imageView.image?.size ?? .zero
                imageView.frame = NSRect(
                    x: leadingX,
                    y: ((bounds.height - imageSize.height) / 2).rounded(),
                    width: imageSize.width,
                    height: imageSize.height
                )
                leadingX += imageSize.width + Self.iconSpacing
            }
            let titleHeight = titleLabel.cell?.cellSize.height ?? 16
            titleLabel.frame = NSRect(
                x: leadingX,
                y: ((bounds.height - titleHeight) / 2).rounded(),
                width: max(0, bounds.width - leadingX),
                height: titleHeight
            )
        }
    }

    final class MinimalCellView: TableCellView {
        let titleLabel = Label()

        override func setup() {
            super.setup()
            addSubview(titleLabel)
            titleLabel.snp.makeConstraints { make in
                make.leading.trailing.centerY.equalToSuperview()
            }
            titleLabel.maximumNumberOfLines = 1
        }
    }

    /// A copy of the sidebar view controller's section header.
    final class SectionHeaderView: LayerBackedView {
        private let titleLabel = Label()

        override func setup() {
            super.setup()

            addSubview(titleLabel)

            titleLabel.snp.makeConstraints { make in
                make.leading.trailing.equalToSuperview()
                make.top.equalToSuperview().inset(2)
            }

            titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
            titleLabel.textColor = .secondaryLabelColor
            titleLabel.alignment = .left
            titleLabel.maximumNumberOfLines = 1
        }

        func configure(title: String) {
            titleLabel.stringValue = title
        }
    }

    /// A copy of the app's `SidebarTableRowView`.
    final class SidebarRowView: TableRowView {
        override var backgroundColor: NSColor {
            set {}
            get { isEmphasized ? Self.emphasizedBackgroundColor : .disabledControlTextColor }
        }

        private static let emphasizedBackgroundColor = NSColor.controlAccentColor.withSystemEffect(.deepPressed)
    }
}

extension Duration {
    fileprivate var benchmarkMilliseconds: Double {
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}
