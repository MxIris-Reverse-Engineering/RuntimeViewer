import AppKit
import QuartzCore

/// Scrolls a scroll view at a steady speed, a step on every frame of its display's display link,
/// and times each frame: the work the step took on the main thread — the scroll, then the
/// window's layout and drawing — and the interval since the frame before, which shows the frames
/// the display missed. A development tool: Debug ▸ Measure Sidebar Scrolling runs it on the
/// sidebar's list.
///
/// The scroll runs back and forth across the whole scrollable range, so a short list is scrolled
/// for as long as a long one and the two can be compared, as a user flicking up and down would.
/// It moves the clip view directly — `scroll(to:)`, then `reflectScrolledClipView(_:)` — not
/// through scroll-wheel events, and draws the window before the step returns, so the frame's work
/// happens where it can be timed. A pass that does not scroll (`Motion.none`) only records the
/// frames while something else scrolls the view, such as the user's trackpad.
///
/// The document view is taken to be flipped, as a table's is: the range runs from the top content
/// inset above the first row to the bottom inset below the last.
@MainActor
public final class ScrollViewScrollingBenchmark: NSObject {
    public enum Motion: Equatable, Sendable {
        /// Back and forth at `pointsPerSecond`, starting `startFraction` of the way down the
        /// scrollable range.
        case steady(pointsPerSecond: Double, startFraction: Double)

        /// No scrolling of its own.
        case none
    }

    public struct Pass: Equatable, Sendable {
        public var name: String

        public var motion: Motion

        public var duration: TimeInterval

        public init(name: String, motion: Motion, duration: TimeInterval) {
            self.name = name
            self.motion = motion
            self.duration = duration
        }
    }

    public struct PassResult: Equatable, Sendable {
        public let pass: Pass

        public let summary: FrameTimingSummary

        /// How far the view scrolled over the pass, both ways added up.
        public let scrolledDistance: CGFloat
    }

    private struct RunningPass {
        let identifier: Int

        let pass: Pass

        let continuation: CheckedContinuation<PassResult, Never>

        var displayLink: CADisplayLink?

        /// The target timestamp of the first frame, from which the scroll's position is worked out.
        var startTargetTimestamp: CFTimeInterval?

        var previousTimestamp: CFTimeInterval?

        var frameIntervals: [TimeInterval] = []

        var workDurations: [TimeInterval] = []

        var nominalFrameDuration: TimeInterval = 0

        var previousOriginY: CGFloat

        var scrolledDistance: CGFloat = 0
    }

    private let scrollView: NSScrollView

    private var runningPass: RunningPass?

    private var lastRunIdentifier = 0

    public init(scrollView: NSScrollView) {
        self.scrollView = scrollView
        super.init()
    }

    /// Runs the pass to its end, or until the view leaves its window. One pass at a time.
    public func run(_ pass: Pass) async -> PassResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<PassResult, Never>) in
            MainActor.assumeIsolated {
                begin(pass, continuation: continuation)
            }
        }
    }

    private func begin(_ pass: Pass, continuation: CheckedContinuation<PassResult, Never>) {
        precondition(runningPass == nil, "A ScrollViewScrollingBenchmark runs one pass at a time.")
        lastRunIdentifier += 1
        let runIdentifier = lastRunIdentifier
        let clipView = scrollView.contentView

        if case .steady(_, let startFraction) = pass.motion, let range = scrollableRange() {
            scroll(clipView, toOriginY: Self.originY(travelled: (range.upperBound - range.lowerBound) * startFraction, in: range))
        }

        runningPass = RunningPass(identifier: runIdentifier, pass: pass, continuation: continuation, previousOriginY: clipView.bounds.origin.y)

        let displayLink = scrollView.displayLink(target: self, selector: #selector(step(_:)))
        if let maximumFramesPerSecond = scrollView.window?.screen?.maximumFramesPerSecond {
            let framesPerSecond = Float(maximumFramesPerSecond)
            displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: framesPerSecond, maximum: framesPerSecond, preferred: framesPerSecond)
        }
        displayLink.add(to: .main, forMode: .common)
        runningPass?.displayLink = displayLink

        // A display link stops calling back once its view leaves the screen; the pass ends anyway.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(pass.duration + 3))
            guard let self, runningPass?.identifier == runIdentifier else { return }
            finish()
        }
    }

    @objc private func step(_ displayLink: CADisplayLink) {
        guard var runningPass else {
            displayLink.invalidate()
            return
        }
        guard scrollView.window != nil else {
            finish()
            return
        }

        let frameDuration = displayLink.targetTimestamp - displayLink.timestamp
        if frameDuration > 0 {
            runningPass.nominalFrameDuration = frameDuration
        }
        if let previousTimestamp = runningPass.previousTimestamp {
            runningPass.frameIntervals.append(displayLink.timestamp - previousTimestamp)
        }
        runningPass.previousTimestamp = displayLink.timestamp

        // The first frame only starts the clock: the view is already at the start.
        guard let startTargetTimestamp = runningPass.startTargetTimestamp else {
            runningPass.startTargetTimestamp = displayLink.targetTimestamp
            self.runningPass = runningPass
            return
        }

        let elapsedDuration = displayLink.targetTimestamp - startTargetTimestamp
        guard elapsedDuration < runningPass.pass.duration else {
            self.runningPass = runningPass
            finish()
            return
        }

        let clipView = scrollView.contentView
        if case .steady(let pointsPerSecond, let startFraction) = runningPass.pass.motion, let range = scrollableRange() {
            let travelledDistance = (range.upperBound - range.lowerBound) * startFraction + pointsPerSecond * elapsedDuration
            let workStart = CACurrentMediaTime()
            scroll(clipView, toOriginY: Self.originY(travelled: travelledDistance, in: range))
            runningPass.workDurations.append(CACurrentMediaTime() - workStart)
        }

        let originY = clipView.bounds.origin.y
        runningPass.scrolledDistance += abs(originY - runningPass.previousOriginY)
        runningPass.previousOriginY = originY
        self.runningPass = runningPass
    }

    private func finish() {
        guard let runningPass else { return }
        self.runningPass = nil
        runningPass.displayLink?.invalidate()
        let summary = FrameTimingSummary(
            frameIntervals: runningPass.frameIntervals,
            workDurations: runningPass.workDurations,
            nominalFrameDuration: runningPass.nominalFrameDuration
        )
        runningPass.continuation.resume(returning: PassResult(pass: runningPass.pass, summary: summary, scrolledDistance: runningPass.scrolledDistance))
    }

    /// Scrolls and draws the window, as the end of the run loop turn would.
    private func scroll(_ clipView: NSClipView, toOriginY originY: CGFloat) {
        clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: originY))
        scrollView.reflectScrolledClipView(clipView)
        scrollView.window?.displayIfNeeded()
    }

    /// The clip view's origins from the first row under the top inset to the last row above the
    /// bottom inset, or `nil` when everything fits.
    private func scrollableRange() -> ClosedRange<CGFloat>? {
        guard let documentView = scrollView.documentView else { return nil }
        let clipView = scrollView.contentView
        let lowestOriginY = -clipView.contentInsets.top
        let highestOriginY = documentView.frame.height - clipView.bounds.height + clipView.contentInsets.bottom
        guard highestOriginY > lowestOriginY else { return nil }
        return lowestOriginY ... highestOriginY
    }

    /// Where a scroll that has travelled `distance` from the top of `range`, turning back at
    /// either end, has got to.
    static func originY(travelled distance: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return range.lowerBound }
        let phase = distance.truncatingRemainder(dividingBy: span * 2)
        return range.lowerBound + (phase <= span ? phase : span * 2 - phase)
    }
}
