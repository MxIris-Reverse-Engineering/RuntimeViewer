#if canImport(AppKit) && !targetEnvironment(macCatalyst)

import Foundation

/// What a run of frames cost: how long each frame's work took against the frame's budget, and
/// how many frames the display missed. Built from what `ScrollViewScrollingBenchmark` records on
/// its display link — the interval between one frame's callback and the next, and the time the
/// work of each frame took on the main thread.
///
/// An interval longer than one and a half frame durations is a hitch: it missed one frame for
/// each frame duration it ran past the first, to the nearest frame, and the time past the first
/// counts towards the hitch time ratio. That ratio is Apple's measure of how a scroll feels — the
/// time spent past the budget per second of scrolling, in milliseconds per second: under 5 is
/// good, 5 to 10 is noticeable and over 10 is bad.
public struct FrameTimingSummary: Equatable, Sendable {
    /// The frames timed: one more than the intervals, since the first frame only starts the clock.
    public let frameCount: Int

    /// One refresh of the display the frames were timed on.
    public let nominalFrameDuration: TimeInterval

    /// From the first frame to the last.
    public let elapsedDuration: TimeInterval

    /// Zero when no work was timed — a recording of frames something else drove.
    public let medianWorkDuration: TimeInterval

    public let percentile95WorkDuration: TimeInterval

    public let maximumWorkDuration: TimeInterval

    /// The frames whose work alone took longer than a refresh.
    public let framesOverBudget: Int

    public let missedFrameCount: Int

    /// Milliseconds past the budget per second of frames.
    public let hitchTimeRatio: Double

    public init(frameIntervals: [TimeInterval], workDurations: [TimeInterval], nominalFrameDuration: TimeInterval) {
        self.nominalFrameDuration = nominalFrameDuration
        frameCount = frameIntervals.isEmpty ? 0 : frameIntervals.count + 1
        elapsedDuration = frameIntervals.reduce(0, +)

        let sortedWorkDurations = workDurations.sorted()
        medianWorkDuration = Self.percentile(0.5, ofSorted: sortedWorkDurations)
        percentile95WorkDuration = Self.percentile(0.95, ofSorted: sortedWorkDurations)
        maximumWorkDuration = sortedWorkDurations.last ?? 0
        framesOverBudget = nominalFrameDuration > 0 ? workDurations.count(where: { $0 > nominalFrameDuration }) : 0

        var missedFrameCount = 0
        var hitchDuration: TimeInterval = 0
        if nominalFrameDuration > 0 {
            for frameInterval in frameIntervals where frameInterval > nominalFrameDuration * 1.5 {
                missedFrameCount += Int((frameInterval / nominalFrameDuration).rounded()) - 1
                hitchDuration += frameInterval - nominalFrameDuration
            }
        }
        self.missedFrameCount = missedFrameCount
        hitchTimeRatio = elapsedDuration > 0 ? hitchDuration * 1000 / elapsedDuration : 0
    }

    /// The nearest-rank percentile: the smallest value at least `fraction` of the values are not
    /// greater than.
    private static func percentile(_ fraction: Double, ofSorted sortedValues: [TimeInterval]) -> TimeInterval {
        guard !sortedValues.isEmpty else { return 0 }
        let rank = Int((fraction * Double(sortedValues.count)).rounded(.up))
        return sortedValues[min(max(rank, 1), sortedValues.count) - 1]
    }
}

#endif
