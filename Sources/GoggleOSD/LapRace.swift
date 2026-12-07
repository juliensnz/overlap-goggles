import Foundation

/// A race as the widget needs it: gate passes on a clock, plus what the phone knows from before (the track PB, the
/// pack's laps left). Everything the widget shows is derived from this and the time, so the same race at the same
/// instant always draws the same frame.
public struct LapRace: Equatable, Sendable {
    /// Laps of the format, nil for an open race (ended by `finish`).
    public var total: Int?
    /// The track's best lap before this race.
    public var pbBefore: Double?
    /// Laps left on the pack before landing, from its history; nil when unknown.
    public var packLeft: Int?
    /// The first gate pass (seconds, any monotonic clock); nil while waiting for it.
    public private(set) var startedAt: Double?
    public private(set) var laps: [Double] = []
    public private(set) var lastPassAt: Double?
    /// Set by `finish` for an open race; a fixed-lap race finishes on its last lap.
    public private(set) var finishedAt: Double?

    public init(total: Int? = nil, pbBefore: Double? = nil, packLeft: Int? = nil) {
        self.total = total
        self.pbBefore = pbBefore
        self.packLeft = packLeft
    }

    /// A gate pass at `time`: the first one starts the race, every other one closes a lap. `lap` gives the lap's
    /// time when the timer measured it more precisely than this clock (the phone's frame-accurate crossing).
    public mutating func pass(at time: Double, lap: Double? = nil) {
        guard finishedAt == nil else { return }
        guard let start = startedAt else { startedAt = time; return }
        laps.append(lap ?? time - (lastPassAt ?? start))
        lastPassAt = time
        if let total, laps.count >= total { finishedAt = time }
    }

    /// Ends an open race at its last pass.
    public mutating func finish() {
        guard finishedAt == nil, let last = lastPassAt else { return }
        finishedAt = last
    }

    /// A race already flown (tests, samples): started at `start`, laps closed in order.
    public static func flown(_ laps: [Double], start: Double = 0, total: Int? = nil, pbBefore: Double? = nil,
                             packLeft: Int? = nil) -> LapRace {
        var race = LapRace(total: total, pbBefore: pbBefore, packLeft: packLeft)
        race.pass(at: start)
        var t = start
        for lap in laps { t += lap; race.pass(at: t) }
        return race
    }

    public var best: Double? { laps.min() }
    /// The track PB counting this race.
    public var pb: Double? { [pbBefore, best].compactMap { $0 }.min() }

    /// What the last lap was, compared with what came before it.
    public var lastEvent: LapEvent? {
        guard let last = laps.last else { return nil }
        let prev = laps.dropLast()
        let prevBest = prev.min()
        let pbRef = [pbBefore, prevBest].compactMap { $0 }.min()
        if let pbRef, last < pbRef { return LapEvent(kind: .pb, lap: last, reference: pbRef) }
        guard let prevBest else { return LapEvent(kind: .first, lap: last, reference: nil) }
        return LapEvent(kind: last < prevBest ? .best : .slower, lap: last, reference: prevBest)
    }

    /// The summary shows once the last lap's moment has played (2.2 s at least), so the last pass still gets its result.
    public func isOver(at now: Double) -> Bool {
        guard let end = finishedAt else { return false }
        return now - end >= max(LapEvent.summaryDelay, (lastEvent?.kind.duration ?? 0) / 1000)
    }

    /// The running lap's time; 0 before the start and after the end.
    public func running(at now: Double) -> Double {
        guard let start = startedAt, finishedAt == nil else { return 0 }
        return max(0, now - (lastPassAt ?? start))
    }

    /// Milliseconds since the last pass, while its moment is still playing.
    public func eventAge(at now: Double) -> Double? {
        guard let pass = lastPassAt, let event = lastEvent else { return nil }
        let age = (now - pass) * 1000
        return age >= 0 && age < event.kind.duration ? age : nil
    }
}

/// A gate pass and what it meant.
public struct LapEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case first, slower, best, pb

        /// How long the lap result stays up, ms.
        public var duration: Double {
            switch self {
            case .first, .slower: return 1400
            case .best: return 2000
            case .pb: return 3000
            }
        }
    }

    public var kind: Kind
    public var lap: Double
    /// The best before this lap (or the old PB for `.pb`); nil on the first lap.
    public var reference: Double?
    public var delta: Double? { reference.map { lap - $0 } }

    public static let summaryDelay = 2.2
}
