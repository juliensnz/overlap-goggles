import Foundation

/// What the goggles' lap-time pane shows. Built from the phone's race events (later: the Recorder/cockpit link).
public struct LapOSDState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// Before the first gate pass: the pilot sees the pane is alive.
        case ready
        /// Racing: the current lap's running time.
        case racing(currentLap: Double)
        /// Race over: best lap and lap count.
        case finished
    }

    public var phase: Phase
    /// Laps completed so far.
    public var lapsDone: Int
    /// Laps of the race format, if it has a fixed count ("LAP 3/5").
    public var lapsTotal: Int?
    public var lastLap: Double?
    public var bestLap: Double?
    /// Last lap minus the best lap *before* it (negative: a new best). Nil on the first lap.
    public var lastDelta: Double?

    public init(phase: Phase, lapsDone: Int = 0, lapsTotal: Int? = nil, lastLap: Double? = nil,
                bestLap: Double? = nil, lastDelta: Double? = nil) {
        self.phase = phase
        self.lapsDone = lapsDone
        self.lapsTotal = lapsTotal
        self.lastLap = lastLap
        self.bestLap = bestLap
        self.lastDelta = lastDelta
    }

    /// The state after one more lap of `time` seconds; keeps best and delta like the phone does.
    public func addingLap(_ time: Double) -> LapOSDState {
        var next = self
        next.lapsDone += 1
        next.lastLap = time
        next.lastDelta = bestLap.map { time - $0 }
        next.bestLap = min(bestLap ?? time, time)
        next.phase = lapsTotal.map { next.lapsDone >= $0 } == true ? .finished : .racing(currentLap: 0)
        return next
    }

    /// The text the pane draws, so a frame is only re-encoded when something visible changed.
    public var lines: OSDLines {
        let counter = "LAP \(min(lapsDone + 1, lapsTotal ?? .max))" + (lapsTotal.map { "/\($0)" } ?? "")
        switch phase {
        case .ready:
            return OSDLines(label: "OVERLAP", main: "READY", detail: nil, delta: nil)
        case .racing(let current):
            return OSDLines(label: counter, main: OSDTime.running(current),
                            detail: lastLap.map { "LAST " + OSDTime.lap($0) }, delta: lastDelta.map(OSDTime.delta))
        case .finished:
            return OSDLines(label: "\(lapsDone) LAPS", main: bestLap.map(OSDTime.lap) ?? "—",
                            detail: "BEST", delta: nil)
        }
    }
}

/// The pane's text, line by line. Equal lines draw equal pixels.
public struct OSDLines: Equatable, Sendable {
    public var label: String
    public var main: String
    public var detail: String?
    public var delta: OSDDelta?
}

public struct OSDDelta: Equatable, Sendable {
    public var text: String
    public var faster: Bool
}

/// Time strings. Same shape as the iOS app's `Fmt.lap` ("12.34", "1:05.20"), but always with a dot: the pane is
/// not localized, and the goggles show it next to Betaflight's own OSD, which uses dots.
public enum OSDTime {
    public static func lap(_ v: Double) -> String {
        guard v.isFinite, v >= 0 else { return "—" }
        let cs = Int((v * 100).rounded())
        let m = cs / 6000, s = cs / 100 % 60, f = cs % 100
        return m > 0 ? String(format: "%d:%02d.%02d", m, s, f) : String(format: "%d.%02d", s, f)
    }

    /// The running clock, in tenths: ten repaints a second at most.
    public static func running(_ v: Double) -> String {
        let ds = Int(max(0, v) * 10)
        let m = ds / 600, s = ds / 10 % 60, f = ds % 10
        return m > 0 ? String(format: "%d:%02d.%d", m, s, f) : String(format: "%d.%d", s, f)
    }

    public static func delta(_ v: Double) -> OSDDelta {
        let cs = Int((abs(v) * 100).rounded())
        let text = (v < 0 ? "−" : "+") + String(format: "%d.%02d", cs / 100, cs % 100)
        return OSDDelta(text: text, faster: v < 0)
    }
}
