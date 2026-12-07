import Foundation

/// The sample race of the design canvas: lap 2 a new best, lap 3 slow, lap 4 beats the 12.48 track PB.
public enum WidgetDemo {
    public static let laps: [Double] = [13.42, 12.97, 14.88, 12.36, 12.84]
    public static let pbBefore = 12.48

    /// Flies the sample race through `sender` (already started), `speed` times faster than real time.
    public static func fly(_ sender: WidgetSender, laps count: Int = 5, speed: Double = 1, packLeft: Int? = 6,
                           log: @escaping (String) -> Void = { print($0) }) async throws {
        var race = LapRace(total: count, pbBefore: pbBefore, packLeft: packLeft)
        sender.update(race)
        try await Task.sleep(for: .seconds(2 / speed))
        race.pass(at: WidgetSender.now())
        sender.update(race)
        for i in 0..<count {
            let lap = laps[i % laps.count]
            try await Task.sleep(for: .seconds(lap / speed))
            race.pass(at: WidgetSender.now(), lap: lap)   // the sample's time, even when flown faster
            race.packLeft = packLeft.map { max(0, $0 - i - 1) }
            sender.update(race)
            log("lap \(i + 1): \(OSDTime.lap(lap))\(race.lastEvent.map { " (\($0.kind))" } ?? "")")
        }
        try await Task.sleep(for: .seconds(max(LapEvent.summaryDelay, 3) + 3))
    }

}

/// `goggle-osd widget-render`: every state and placement as PNGs, to judge the widget without goggles.
public enum WidgetSamples {
    public static func states() -> [(String, LapRace, Double, WidgetSettings)] {
        let pb = WidgetDemo.pbBefore, l = WidgetDemo.laps
        func race(_ n: Int, total: Int? = 5, pack: Int? = 4) -> LapRace { .flown(Array(l.prefix(n)), total: total, pbBefore: pb, packLeft: pack) }
        func end(_ r: LapRace) -> Double { l.prefix(r.laps.count).reduce(0, +) }
        var standard = WidgetSettings()
        standard.layout = .standard
        var compact = standard; compact.layout = .compact
        var extended = standard; extended.layout = .extended
        var calm = standard; calm.calm = true
        var ready = LapRace(total: 5, pbBefore: pb)
        ready.packLeft = 6
        return [
            ("01-ready", ready, 0, standard),
            ("02-lap1-running", race(0), 8.4, standard),
            ("03-ahead", race(3), end(race(3)) + 9.1, standard),
            ("04-behind", race(2), end(race(2)) + 13.3, standard),
            ("05-slower", race(3), end(race(3)) + 0.6, standard),
            ("06-new-best", race(2), end(race(2)) + 0.5, standard),
            ("07-new-pb", race(4), end(race(4)) + 0.5, standard),
            ("08-new-pb-calm", race(4), end(race(4)) + 0.5, calm),
            ("09-compact", race(2), end(race(2)) + 6.2, compact),
            ("10-compact-pb", race(4), end(race(4)) + 0.5, compact),
            ("11-extended-pack-low", race(4, pack: 1), end(race(4)) + 5.6, extended),
            ("12-summary", race(5), end(race(5)) + 4, standard),
        ]
    }

    public static func write(to dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let (w, h) = (BridgeProtocol.panelWidth, BridgeProtocol.panelHeight)
        let panel = FakeBridge.fpvBackground(width: w, height: h)
        for (name, race, t, settings) in states() {
            let look = WidgetLook.make(race, at: t, settings: settings)
            let pane = LapWidgetRenderer.render(look)
            try BGRAImage.checkerboard(width: pane.width, height: pane.height).compositing(pane, x: 0, y: 0)
                .writePNG(to: dir.appendingPathComponent("\(name).png"))
        }
        // The eight placements, on the panel.
        let race = LapRace.flown(Array(WidgetDemo.laps.prefix(3)), total: 5, pbBefore: WidgetDemo.pbBefore)
        for anchor in WidgetAnchor.allCases {
            var s = WidgetSettings()
            s.placement.anchor = anchor
            let pane = LapWidgetRenderer.render(WidgetLook.make(race, at: 49.4, settings: s))
            let o = s.placement.origin(width: pane.width, height: pane.height)
            try panel.compositing(pane, x: o.x, y: o.y).writePNG(to: dir.appendingPathComponent("place-\(anchor.rawValue).png"))
        }
    }
}
