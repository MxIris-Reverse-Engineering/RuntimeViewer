#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import AppKit
import QuartzCore

/// Scrolls a scroll view, a step on every frame of its display's display link, and times each
/// frame: the interval since the frame before, which shows the frames the display missed, and how
/// long the main thread was busy over it. A development tool: Debug ▸ Measure Sidebar Scrolling
/// runs it on the sidebar's list.
///
/// It scrolls in one of two ways (`Motion`):
///
/// - **Steady**: back and forth across the whole scrollable range at a constant speed, moving the
///   clip view directly — `scroll(to:)`, then `reflectScrolledClipView(_:)` — and drawing the
///   window before the step returns, so the scroll's own work is timed apart (the pass's work
///   durations). A short list is scrolled for as long as a long one, so the two can be compared.
/// - **Wheel ticks**: a mouse's scroll wheel turned fast, one notch every few frames, each a
///   line-based scroll-wheel event handed to the scroll view's `scrollWheel(with:)`, so that
///   AppKit's own handling of the event — its smooth-scrolling animation included — does the
///   scrolling. It turns one way until ten notches no longer move the list, then the other.
///   (Trackpad gestures cannot be measured this way: events carrying a scroll phase, handed to
///   the scroll view, posted to the app's queue or to its process, never moved the list.)
///
/// A pass that does not scroll (`Motion.none`) only records the frames while something else
/// scrolls the view, such as the user's trackpad.
///
/// The document view is taken to be flipped, as a table's is: the range runs from the top content
/// inset above the first row to the bottom inset below the last.
@MainActor
public final class ScrollViewScrollingBenchmark: NSObject {
    public enum Motion: Equatable, Sendable {
        /// Back and forth at `pointsPerSecond`, starting `startFraction` of the way down the
        /// scrollable range.
        case steady(pointsPerSecond: Double, startFraction: Double)

        /// A notch of `linesPerTick` lines every `framesBetweenTicks` frames.
        case wheelTicks(linesPerTick: Int, framesBetweenTicks: Int)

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

        /// The frames, with the steady scroll's own work as their work durations (none for the
        /// other motions).
        public let summary: FrameTimingSummary

        /// The same frames, with how long the main thread was busy over each as their work
        /// durations: everything it did between two frames — handling events, the scroll, layout,
        /// drawing, committing the frame — and nothing while it waited for work.
        public let mainThreadSummary: FrameTimingSummary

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

        var mainThreadBusyDurations: [TimeInterval] = []

        var nominalFrameDuration: TimeInterval = 0

        var previousOriginY: CGFloat

        var scrolledDistance: CGFloat = 0

        var framesUntilNextWheelTick = 0

        var wheelTicksSinceDirectionCheck = 0

        /// The sign of the next notches' lines: negative scrolls towards the end of the list.
        var wheelDirection = -1

        var originYAtWheelDirectionCheck: CGFloat?
    }

    /// Ten notches that moved the list less than this ran into an end of it.
    private static let stuckWheelDistance: CGFloat = 50

    private static let wheelTicksPerDirectionCheck = 10

    private let scrollView: NSScrollView

    private var runningPass: RunningPass?

    private var lastRunIdentifier = 0

    private var mainThreadObserver: CFRunLoopObserver?

    /// When the main thread last woke up, or `nil` while it waits.
    private var mainThreadBusySince: CFTimeInterval?

    private var mainThreadBusyDurationSinceLastFrame: CFTimeInterval = 0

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
        startObservingMainThread()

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
        let mainThreadBusyDuration = takeMainThreadBusyDuration()
        if let previousTimestamp = runningPass.previousTimestamp {
            runningPass.frameIntervals.append(displayLink.timestamp - previousTimestamp)
            runningPass.mainThreadBusyDurations.append(mainThreadBusyDuration)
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
        switch runningPass.pass.motion {
        case .steady(let pointsPerSecond, let startFraction):
            if let range = scrollableRange() {
                let travelledDistance = (range.upperBound - range.lowerBound) * startFraction + pointsPerSecond * elapsedDuration
                let workStart = CACurrentMediaTime()
                scroll(clipView, toOriginY: Self.originY(travelled: travelledDistance, in: range))
                runningPass.workDurations.append(CACurrentMediaTime() - workStart)
            }
        case .wheelTicks(let linesPerTick, let framesBetweenTicks):
            postWheelTick(for: &runningPass, linesPerTick: linesPerTick, framesBetweenTicks: framesBetweenTicks)
        case .none:
            break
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
        stopObservingMainThread()
        let summary = FrameTimingSummary(
            frameIntervals: runningPass.frameIntervals,
            workDurations: runningPass.workDurations,
            nominalFrameDuration: runningPass.nominalFrameDuration
        )
        let mainThreadSummary = FrameTimingSummary(
            frameIntervals: runningPass.frameIntervals,
            workDurations: runningPass.mainThreadBusyDurations,
            nominalFrameDuration: runningPass.nominalFrameDuration
        )
        runningPass.continuation.resume(returning: PassResult(
            pass: runningPass.pass,
            summary: summary,
            mainThreadSummary: mainThreadSummary,
            scrolledDistance: runningPass.scrolledDistance
        ))
    }

    // MARK: - Steady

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

    // MARK: - Wheel Ticks

    private func postWheelTick(for runningPass: inout RunningPass, linesPerTick: Int, framesBetweenTicks: Int) {
        guard runningPass.framesUntilNextWheelTick <= 0 else {
            runningPass.framesUntilNextWheelTick -= 1
            return
        }
        runningPass.framesUntilNextWheelTick = framesBetweenTicks - 1

        let originY = scrollView.contentView.bounds.origin.y
        if runningPass.wheelTicksSinceDirectionCheck >= Self.wheelTicksPerDirectionCheck {
            if let originYAtWheelDirectionCheck = runningPass.originYAtWheelDirectionCheck, abs(originY - originYAtWheelDirectionCheck) < Self.stuckWheelDistance {
                runningPass.wheelDirection = -runningPass.wheelDirection
            }
            runningPass.wheelTicksSinceDirectionCheck = 0
        }
        if runningPass.wheelTicksSinceDirectionCheck == 0 {
            runningPass.originYAtWheelDirectionCheck = originY
        }
        runningPass.wheelTicksSinceDirectionCheck += 1

        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(linesPerTick * runningPass.wheelDirection), wheel2: 0, wheel3: 0),
              let scrollEvent = NSEvent(cgEvent: event)
        else { return }
        scrollView.scrollWheel(with: scrollEvent)
    }

    // MARK: - Main Thread

    /// Adds up the time the main run loop spends awake, from waking up to going back to wait.
    private func startObservingMainThread() {
        mainThreadBusySince = CACurrentMediaTime()
        mainThreadBusyDurationSinceLastFrame = 0
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.mainThreadBusySince = now
                } else if let mainThreadBusySince = self.mainThreadBusySince {
                    self.mainThreadBusyDurationSinceLastFrame += now - mainThreadBusySince
                    self.mainThreadBusySince = nil
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        mainThreadObserver = observer
    }

    private func stopObservingMainThread() {
        if let mainThreadObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), mainThreadObserver, .commonModes)
            CFRunLoopObserverInvalidate(mainThreadObserver)
        }
        mainThreadObserver = nil
        mainThreadBusySince = nil
    }

    /// The main thread's busy time since the last frame, the part of the current stretch up to now
    /// included, which then counts towards the next frame.
    private func takeMainThreadBusyDuration() -> CFTimeInterval {
        let now = CACurrentMediaTime()
        var busyDuration = mainThreadBusyDurationSinceLastFrame
        if let mainThreadBusySince {
            busyDuration += now - mainThreadBusySince
            self.mainThreadBusySince = now
        }
        mainThreadBusyDurationSinceLastFrame = 0
        return busyDuration
    }
}

#endif
