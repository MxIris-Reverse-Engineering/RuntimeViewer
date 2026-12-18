import Foundation

/// The scroll-wheel events of one two-finger flick on a trackpad, in the order the trackpad sends
/// them: the gesture — a began event, changed events while the fingers move, an ended event —
/// and then the momentum the system adds once the fingers lift, from its first event to its last,
/// slowing down by a constant factor an event. `ScrollViewScrollingBenchmark` posts them to the
/// app, two to a frame, so that a scroll view scrolls through AppKit's own handling of scroll
/// events, momentum and responsive scrolling included, as under the user's fingers.
///
/// Deltas are in points, positive towards the top of the content (a scroll up), as a continuous
/// scroll-wheel event carries them.
public struct TrackpadFlickSequence: Equatable, Sendable {
    public enum GesturePhase: Equatable, Sendable {
        case none, began, changed, ended
    }

    public enum MomentumPhase: Equatable, Sendable {
        case none, began, continued, ended
    }

    public struct Event: Equatable, Sendable {
        public let gesturePhase: GesturePhase

        public let momentumPhase: MomentumPhase

        public let delta: Double
    }

    public let events: [Event]

    /// - Parameters:
    ///   - delta: How far each event of the gesture moves the content; the momentum starts at it.
    ///   - gestureEventCount: The changed events between the began and the ended one.
    ///   - momentumDecay: The factor each momentum event's delta is the previous one's.
    ///   - smallestMomentumDelta: The momentum ends with the first event that would move less.
    public init(delta: Double, gestureEventCount: Int = 10, momentumDecay: Double = 0.96, smallestMomentumDelta: Double = 0.5) {
        var events: [Event] = [Event(gesturePhase: .began, momentumPhase: .none, delta: 0)]
        for _ in 0 ..< gestureEventCount {
            events.append(Event(gesturePhase: .changed, momentumPhase: .none, delta: delta))
        }
        events.append(Event(gesturePhase: .ended, momentumPhase: .none, delta: 0))

        var momentumDelta = delta
        events.append(Event(gesturePhase: .none, momentumPhase: .began, delta: momentumDelta))
        if momentumDecay > 0, momentumDecay < 1 {
            while abs(momentumDelta * momentumDecay) >= smallestMomentumDelta {
                momentumDelta *= momentumDecay
                events.append(Event(gesturePhase: .none, momentumPhase: .continued, delta: momentumDelta))
            }
        }
        events.append(Event(gesturePhase: .none, momentumPhase: .ended, delta: 0))
        self.events = events
    }

    /// How far the whole flick moves the content.
    public var totalDistance: Double {
        events.reduce(0) { $0 + $1.delta }
    }
}
