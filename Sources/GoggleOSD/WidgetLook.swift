import Foundation

/// The colours the widget uses. Mint is a best; faster and slower are the delta (the footage colours); warning is
/// the pack; ink is black text on the mint card.
public enum WidgetInk: Equatable, Sendable {
    case white, dim, mint, faster, slower, warning, ink, inkSoft
}

/// Everything one frame of the widget shows, already quantised: equal looks draw equal pixels, so the sender only
/// encodes when this changes (the clock in tenths, animations at the sender's tick).
public struct WidgetLook: Equatable, Sendable {
    public enum Mode: Equatable, Sendable { case compact, standard, extended, summary }

    public struct Bar: Equatable, Sendable {
        /// Per mille of the bar's range.
        public var fill: Int
        public var fillInk: WidgetInk
        public var bestTick: Int?
        public var pbTick: Int?
    }

    public struct Stat: Equatable, Sendable {
        public var key: String
        public var value: String
        public var ink: WidgetInk
    }

    public struct Summary: Equatable, Sendable {
        public var kicker: String
        public var best: String
        public var versus: String
        public var versusInk: WidgetInk
        public var newPB: Bool
        public var stats: [Stat]
        /// One per lap: height per mille of the bar area, best in mint.
        public var bars: [(height: Int, best: Bool, label: String)]

        public static func == (a: Summary, b: Summary) -> Bool {
            a.kicker == b.kicker && a.best == b.best && a.versus == b.versus && a.newPB == b.newPB && a.stats == b.stats
                && a.bars.map(\.height) == b.bars.map(\.height) && a.bars.map(\.label) == b.bars.map(\.label)
        }
    }

    public var mode: Mode
    public var kicker = ""
    public var main = ""
    public var mainInk = WidgetInk.white
    public var line2 = ""
    public var delta: String?
    public var deltaInk = WidgetInk.faster
    public var chip: String?
    public var badge: String?
    /// 0…100: how far the badge has dropped in.
    public var badgeIn = 0
    /// 0…100: the card's mix toward mint (a PB).
    public var mint = 0
    /// 0…100: the mint ring (a session best).
    public var ring = 0
    /// 0…100: the glow around the card.
    public var glow = 0
    /// Card scale, per mille (1000 = still).
    public var scale = 1000
    /// The shine's left edge, percent of the card width; nil when none.
    public var shine: Int?
    public var bar: Bar?
    public var stats: [Stat] = []
    public var summary: Summary?
    /// Card opacity, percent.
    public var cardOpacity = 55

    public var onMint: Bool { mint > 50 }
}

extension WidgetLook {
    /// The widget for `race` at `now` (seconds, the race's clock).
    public static func make(_ race: LapRace, at now: Double, settings: WidgetSettings) -> WidgetLook {
        let opacity = Int((min(max(settings.cardOpacity, WidgetSettings.opacityRange.lowerBound), WidgetSettings.opacityRange.upperBound) * 100).rounded())
        if race.isOver(at: now) {
            var look = WidgetLook(mode: .summary)
            look.cardOpacity = opacity
            look.summary = summary(race)
            return look
        }
        let mode: Mode = settings.layout == .compact ? .compact : settings.layout == .standard ? .standard : .extended
        var look = WidgetLook(mode: mode)
        look.cardOpacity = opacity
        let total = race.total.map { "/\($0)" } ?? ""
        guard race.startedAt != nil else {
            look.kicker = mode == .compact ? "GO" : "OVERLAP"
            look.main = "READY"
            look.line2 = race.pbBefore.map { "PB " + OSDTime.lap($0) } ?? "GATE ARMED"
            return look
        }

        let n = race.laps.count
        // After the last lap the clock has stopped: its result stays up, settled, until the summary.
        let age = race.eventAge(at: now) ?? (race.finishedAt != nil ? race.lastEvent.map { $0.kind.duration - 1 } : nil)
        let event = age == nil ? nil : race.lastEvent
        let calm = settings.calm

        if let event, let a = age {
            let kind = event.kind
            look.kicker = mode == .compact ? "\(n)\(total)" : "LAP \(n)\(total)"
            if kind == .pb && !calm { look.mint = percent(a < 1600 ? 1 : 1 - clamp((a - 1600) / 600)) }
            if kind == .best { look.ring = percent(a < 1400 ? 1 : 1 - clamp((a - 1400) / 600)) }
            if kind == .pb && !calm && a < 1000 { look.glow = percent(0.5 - 0.5 * cos(4 * .pi * a / 1000)) }
            if !calm && a < 240 {
                let amp = kind == .pb ? 0.04 : kind == .best ? 0.03 : 0.015
                look.scale = 1000 + Int((amp * sin(.pi * a / 240) * 1000).rounded())
            }
            if kind == .pb && !calm && a > 150 && a < 850 { look.shine = Int((-30 + 160 * clamp((a - 150) / 700)).rounded()) }
            if kind == .pb || kind == .best {
                look.badge = kind == .pb ? "NEW PB" : "NEW BEST"
                look.badgeIn = percent(ease(a / 200))
            }
            look.main = OSDTime.lap(event.lap)
            look.mainInk = kind == .pb ? (look.onMint ? .ink : .mint) : kind == .best ? .mint : .white
            switch kind {
            case .pb: look.line2 = "OLD PB " + OSDTime.lap(event.reference ?? event.lap)
            case .first: look.line2 = "FIRST LAP"
            case .best, .slower: look.line2 = "BEST " + OSDTime.lap(event.reference ?? event.lap)
            }
            if let d = event.delta {
                look.delta = signed(d * ease(a / 400), sign: d)
                look.deltaInk = look.onMint ? .ink : d < 0 ? .faster : .slower
            }
            if settings.showGhostBar {
                let ref = event.reference ?? event.lap
                look.bar = Bar(fill: perMille(event.lap / (ref * 1.25)),
                               fillInk: kind == .pb ? (look.onMint ? .ink : .mint) : kind == .best ? .mint : .white,
                               bestTick: nil, pbTick: nil)
            }
        } else {
            look.kicker = mode == .compact ? "\(min(n + 1, race.total ?? .max))\(total)" : "LAP \(min(n + 1, race.total ?? .max))\(total)"
            // The clock and the bar move in tenths: ten repaints a second at most.
            let running = (race.running(at: now) * 10).rounded(.down) / 10
            look.main = OSDTime.running(running)
            if let last = race.laps.last {
                look.line2 = "LAST " + OSDTime.lap(last)
                if let prevBest = race.laps.dropLast().min() {
                    let d = last - prevBest
                    look.delta = signed(d, sign: d)
                    look.deltaInk = d < 0 ? .faster : .slower
                }
            } else {
                look.line2 = "FIRST LAP"
            }
            if settings.showBestChip, n >= 2, let best = race.best { look.chip = "BEST " + OSDTime.lap(best) }
            if settings.showGhostBar, let ref = race.best ?? race.pbBefore {
                let range = ref * 1.25
                let pbTick = race.pbBefore.flatMap { pb in (race.best.map { pb < $0 - 0.005 } ?? true) ? perMille(pb / range) : nil }
                look.bar = Bar(fill: perMille(running / range), fillInk: running > ref ? .slower : .white,
                               bestTick: race.best.map { perMille($0 / range) }, pbTick: pbTick)
            }
        }
        if mode == .extended { look.stats = stats(race, showPack: settings.showPack) }
        return look
    }

    static func stats(_ race: LapRace, showPack: Bool) -> [Stat] {
        let laps = race.laps
        let avg = laps.isEmpty ? nil : laps.reduce(0, +) / Double(laps.count)
        let spread = laps.count > 1 ? avg.map { a in (laps.map { ($0 - a) * ($0 - a) }.reduce(0, +) / Double(laps.count)).squareRoot() } : nil
        let vsPB = race.best.flatMap { b in race.pbBefore.map { b - $0 } }
        var out = [
            Stat(key: "AVG", value: avg.map(OSDTime.lap) ?? "—", ink: .white),
            Stat(key: "BEST 3", value: bestThree(laps).map(OSDTime.lap) ?? "—", ink: .white),
            Stat(key: "SPREAD", value: spread.map { String(format: "±%.2f", $0) } ?? "—", ink: .white),
            Stat(key: "VS PB", value: vsPB.map { signed($0, sign: $0) } ?? "—", ink: (vsPB ?? 0) < 0 ? .faster : .white),
        ]
        if showPack {
            let p = race.packLeft
            out.append(Stat(key: "PACK", value: p.map { "≈\($0) \($0 == 1 ? "lap" : "laps")" } ?? "—",
                            ink: (p ?? 99) <= 1 ? .warning : .white))
        }
        return out
    }

    static func summary(_ race: LapRace) -> Summary {
        let laps = race.laps
        let total = laps.reduce(0, +)
        let avg = laps.isEmpty ? nil : total / Double(laps.count)
        let spread = laps.count > 1 ? avg.map { a in (laps.map { ($0 - a) * ($0 - a) }.reduce(0, +) / Double(laps.count)).squareRoot() } : nil
        let vsPB = race.best.flatMap { b in race.pbBefore.map { b - $0 } }
        let lo = laps.min() ?? 0, hi = laps.max() ?? 1
        return Summary(
            kicker: "RACE DONE · \(laps.count) LAP\(laps.count == 1 ? "" : "S")",
            best: race.best.map(OSDTime.lap) ?? "—",
            versus: vsPB.map { signed($0, sign: $0) + ($0 < 0 ? " on the old PB" : " to the PB") } ?? "",
            versusInk: (vsPB ?? 0) < 0 ? .faster : .dim,
            newPB: (vsPB ?? 0) < 0,
            stats: [Stat(key: "TOTAL", value: OSDTime.lap(total), ink: .white),
                    Stat(key: "AVG", value: avg.map(OSDTime.lap) ?? "—", ink: .white),
                    Stat(key: "BEST 3", value: bestThree(laps).map(OSDTime.lap) ?? "—", ink: .white),
                    Stat(key: "SPREAD", value: spread.map { String(format: "±%.2f", $0) } ?? "—", ink: .white)],
            bars: laps.map { l in (height: 270 + Int(730 * (hi > lo ? (l - lo) / (hi - lo) : 0)), best: l == lo, label: OSDTime.lap(l)) })
    }

    /// The fastest three laps in a row, as the app counts them.
    static func bestThree(_ laps: [Double]) -> Double? {
        guard laps.count >= 3 else { return nil }
        return (0...(laps.count - 3)).map { laps[$0] + laps[$0 + 1] + laps[$0 + 2] }.min()
    }

    /// "−0.45" / "+1.03", the sign taken from `sign` so a delta counting up from zero keeps its colour and sign.
    static func signed(_ v: Double, sign: Double) -> String {
        (sign < 0 ? "−" : "+") + String(format: "%.2f", abs(v))
    }

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func ease(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 3) }
    static func percent(_ x: Double) -> Int { Int((clamp(x) * 100).rounded()) }
    static func perMille(_ x: Double) -> Int { Int((clamp(x) * 1000).rounded()) }
}
