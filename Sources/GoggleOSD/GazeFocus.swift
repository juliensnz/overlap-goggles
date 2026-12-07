import Foundation

/// Which room window you are looking at, so the Mac can give it the keyboard and pointer: the window under the middle
/// of the view, once the head has rested on it for `dwell` seconds. A glance across a window on the way to another
/// changes nothing, nor does looking at the gap between two (the last window keeps focus).
public struct GazeFocus {
    public var dwell: TimeInterval
    /// Degrees the view's middle must be inside a window's edge, so the edge itself doesn't flicker between two.
    public var margin: Double
    public private(set) var focused: Int?
    private var candidate: (slot: Int, since: TimeInterval)?

    public init(dwell: TimeInterval = 0.35, margin: Double = 1) { (self.dwell, self.margin) = (dwell, margin) }

    /// The slot under the view's middle, if any (`margin` degrees inside its edges).
    public func slot(at yaw: Double, pitch: Double, in layout: RoomLayout) -> Int? {
        layout.slots.firstIndex { s in
            var d = (yaw - s.yaw).truncatingRemainder(dividingBy: 360)
            if d > 180 { d -= 360 } else if d < -180 { d += 360 }
            let halfW = Double(s.width) / layout.pixelsPerDegree / 2, halfH = Double(s.height) / layout.pixelsPerDegree / 2
            return abs(d) < halfW - margin && abs(pitch) < halfH - margin
        }
    }

    /// Feeds one view direction; returns a slot when focus moves to it (once per move).
    public mutating func update(yaw: Double, pitch: Double, layout: RoomLayout, now: TimeInterval) -> Int? {
        guard let s = slot(at: yaw, pitch: pitch, in: layout) else {
            candidate = nil
            return nil
        }
        if s == focused { candidate = nil; return nil }
        if candidate?.slot != s { candidate = (s, now) }
        guard let c = candidate, now - c.since >= dwell else { return nil }
        focused = s
        candidate = nil
        return s
    }

    /// The room changed (windows added, removed or moved): the next look decides again.
    public mutating func reset() { (focused, candidate) = (nil, nil) }
}
