import Foundation
import Testing
@testable import RuntimeViewerUI

/// The arithmetic behind Debug ▸ Measure Sidebar Scrolling: how frames turn into missed frames
/// and a hitch time ratio, and where the back-and-forth scroll is at a given distance.
@Suite("Frame timing summary")
struct FrameTimingSummaryTests {
    private static let frameDuration: TimeInterval = 1.0 / 60

    @Test("frames on time miss nothing")
    func framesOnTime() {
        let summary = FrameTimingSummary(
            frameIntervals: Array(repeating: Self.frameDuration, count: 59),
            workDurations: [],
            nominalFrameDuration: Self.frameDuration
        )
        #expect(summary.frameCount == 60)
        #expect(abs(summary.elapsedDuration - 59 * Self.frameDuration) < 1e-9)
        #expect(summary.missedFrameCount == 0)
        #expect(summary.hitchTimeRatio == 0)
        #expect(summary.medianWorkDuration == 0)
        #expect(summary.framesOverBudget == 0)
    }

    @Test("an interval counts as a hitch only past one and a half frames, and misses the frames it ran past")
    func hitches() {
        // 1.4 frames is jitter; 2 frames missed one; 2.6 frames missed two.
        let frameIntervals = [1.0, 1.4, 2.0, 2.6, 1.0].map { $0 * Self.frameDuration }
        let summary = FrameTimingSummary(frameIntervals: frameIntervals, workDurations: [], nominalFrameDuration: Self.frameDuration)
        #expect(summary.missedFrameCount == 3)
        let expectedHitchDuration = (1.0 + 1.6) * Self.frameDuration
        let expectedRatio = expectedHitchDuration * 1000 / (8.0 * Self.frameDuration)
        #expect(abs(summary.hitchTimeRatio - expectedRatio) < 1e-9)
    }

    @Test("work durations give nearest-rank percentiles and the frames over budget")
    func workPercentiles() {
        let workDurations = (1 ... 20).map { TimeInterval($0) / 1000 }.shuffled()
        let summary = FrameTimingSummary(
            frameIntervals: [Self.frameDuration],
            workDurations: workDurations,
            nominalFrameDuration: Self.frameDuration
        )
        #expect(summary.medianWorkDuration == 0.010)
        #expect(summary.percentile95WorkDuration == 0.019)
        #expect(summary.maximumWorkDuration == 0.020)
        // 17 ms to 20 ms are past a 16.7 ms frame.
        #expect(summary.framesOverBudget == 4)
    }

    @Test("no frames give an empty summary")
    func noFrames() {
        let summary = FrameTimingSummary(frameIntervals: [], workDurations: [], nominalFrameDuration: Self.frameDuration)
        #expect(summary.frameCount == 0)
        #expect(summary.missedFrameCount == 0)
        #expect(summary.hitchTimeRatio == 0)
    }

    @Test("a flick is a gesture followed by momentum that slows down to nothing")
    func flick() {
        let flick = TrackpadFlickSequence(delta: -40, gestureEventCount: 3, momentumDecay: 0.5, smallestMomentumDelta: 4)
        let phases = flick.events.map { "\($0.gesturePhase)/\($0.momentumPhase)" }
        #expect(phases == [
            "began/none", "changed/none", "changed/none", "changed/none", "ended/none",
            "none/began", "none/continued", "none/continued", "none/continued", "none/ended",
        ])
        #expect(flick.events.map(\.delta) == [0, -40, -40, -40, 0, -40, -20, -10, -5, 0])
        #expect(flick.totalDistance == -195)
    }

    @Test("the scroll turns back at either end of its range", arguments: [
        (0.0, -20.0), (50.0, 30.0), (100.0, 80.0), (150.0, 30.0), (200.0, -20.0), (250.0, 30.0),
    ])
    @MainActor
    func backAndForth(travelledDistance: Double, expectedOriginY: Double) {
        let originY = ScrollViewScrollingBenchmark.originY(travelled: travelledDistance, in: -20 ... 80)
        #expect(abs(originY - expectedOriginY) < 1e-9)
    }
}
