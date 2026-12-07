import Foundation
import Testing
@testable import GoggleOSD

@Suite struct WidgetPlacementTests {
    @Test func eightAnchorsLandOnTheirCornerOrEdge() {
        let (w, h) = WidgetPane.standard
        func at(_ a: WidgetAnchor, margin: Int = 40) -> (Int, Int) {
            let o = WidgetPlacement(anchor: a, margin: margin).origin(width: w, height: h)
            return (o.x, o.y)
        }
        #expect(at(.topLeft) == (40, 40))
        #expect(at(.top) == (640, 40))
        #expect(at(.topRight) == (1240, 40))
        #expect(at(.left) == (40, 452))
        #expect(at(.right) == (1240, 452))
        #expect(at(.bottomLeft) == (40, 864))
        #expect(at(.bottom) == (640, 864))
        #expect(at(.bottomRight) == (1240, 864))
        #expect(at(.bottomRight, margin: 120) == (1160, 784))
        #expect(WidgetAnchor.at(column: 1, row: 1) == nil)       // the centre stays clear
    }

    @Test func marginIsClampedAndOriginsStayEvenAndInside() {
        for anchor in WidgetAnchor.allCases {
            for margin in [0, 24, 41, 500] {
                for (w, h) in [WidgetPane.compact, WidgetPane.standard, WidgetPane.extended, WidgetPane.summary] {
                    let o = WidgetPlacement(anchor: anchor, margin: margin).origin(width: w, height: h)
                    #expect(o.x % 2 == 0 && o.y % 2 == 0)
                    let pane = Pane(x: UInt32(o.x), y: UInt32(o.y), width: UInt32(w), height: UInt32(h))
                    #expect(pane.validationError() == nil)
                }
            }
        }
        #expect(WidgetPlacement(anchor: .topLeft, margin: 0).origin(width: 640, height: 176).x == 24)
    }

    @Test func djiZonesAreFlaggedOnlyWhereTheCardOverlaps() {
        let (w, h) = WidgetPane.standard
        let bottomLeft = WidgetPlacement(anchor: .bottomLeft).origin(width: w, height: h)
        #expect(DJIOSDZone.overlapping(paneX: bottomLeft.x, paneY: bottomLeft.y, width: w, height: h).map(\.name) == ["bottom left"])
        let top = WidgetPlacement(anchor: .top).origin(width: w, height: h)
        #expect(DJIOSDZone.overlapping(paneX: top.x, paneY: top.y, width: w, height: h).isEmpty)
    }

    @Test func settingsSurviveJSON() throws {
        var s = WidgetSettings()
        s.placement = WidgetPlacement(anchor: .bottomRight, margin: 64)
        s.layout = .extended
        s.calm = true
        let back = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }
}

@Suite struct LapRaceTests {
    let laps = WidgetDemo.laps   // 13.42, 12.97 (best), 14.88 (slow), 12.36 (PB), 12.84

    @Test func firstPassStartsAndEachPassClosesALap() {
        var r = LapRace(total: 2)
        r.pass(at: 100)
        #expect(r.laps.isEmpty && r.running(at: 103) == 3)
        r.pass(at: 112.5)
        #expect(r.laps == [12.5])
        r.pass(at: 125, lap: 12.48)                        // the timer's own lap time wins
        #expect(r.laps == [12.5, 12.48])
        #expect(!r.isOver(at: 126) && r.isOver(at: 128.1))
        r.pass(at: 140)                                    // after the end: ignored
        #expect(r.laps.count == 2)
    }

    @Test func eachLapIsJudgedAgainstWhatCameBefore() {
        let kinds = (1...5).map { LapRace.flown(Array(laps.prefix($0)), pbBefore: 12.48).lastEvent!.kind }
        #expect(kinds == [.first, .best, .slower, .pb, .slower])
        let pb = LapRace.flown(Array(laps.prefix(4)), pbBefore: 12.48).lastEvent!
        #expect(pb.reference == 12.48 && abs(pb.delta! + 0.12) < 1e-9)
        #expect(LapRace.flown([12.0], pbBefore: 12.48).lastEvent?.kind == .pb)   // a first lap can beat the PB
    }

    @Test func theMomentLastsAsLongAsItsKind() {
        let r = LapRace.flown(Array(laps.prefix(4)), pbBefore: 12.48)
        let end = laps.prefix(4).reduce(0, +)
        #expect(r.eventAge(at: end + 2.9) != nil)
        #expect(r.eventAge(at: end + 3.0) == nil)
    }
}

@Suite struct WidgetLookTests {
    let settings = WidgetSettings()
    let race = LapRace.flown(Array(WidgetDemo.laps.prefix(3)), total: 5, pbBefore: 12.48)
    var end: Double { WidgetDemo.laps.prefix(3).reduce(0, +) }

    @Test func theClockAndBarChangeTenTimesASecond() {
        let a = WidgetLook.make(race, at: end + 5.01, settings: settings)
        let b = WidgetLook.make(race, at: end + 5.09, settings: settings)
        let c = WidgetLook.make(race, at: end + 5.11, settings: settings)
        #expect(a == b && b != c)
        #expect(a.main == "5.0" && a.kicker == "LAP 4/5" && a.line2 == "LAST 14.88" && a.delta == "+1.91")
        #expect(a.chip == "BEST 12.97")
    }

    @Test func barTurnsRedPastTheBest() {
        let behind = WidgetLook.make(race, at: end + 13.3, settings: settings)
        #expect(behind.bar?.fillInk == .slower)
        #expect(WidgetLook.make(race, at: end + 3, settings: settings).bar?.fillInk == .white)
    }

    @Test func thePBMomentFillsTheCardThenFades() {
        let pb = LapRace.flown(Array(WidgetDemo.laps.prefix(4)), total: 5, pbBefore: 12.48)
        let t = WidgetDemo.laps.prefix(4).reduce(0, +)
        let peak = WidgetLook.make(pb, at: t + 0.5, settings: settings)
        #expect(peak.mint == 100 && peak.badge == "NEW PB" && peak.main == "12.36" && peak.mainInk == .ink)
        #expect(peak.shine != nil && peak.delta == "−0.12")
        #expect(WidgetLook.make(pb, at: t + 0.12, settings: settings).scale > 1000)
        let fading = WidgetLook.make(pb, at: t + 1.9, settings: settings)
        #expect(fading.mint > 0 && fading.mint < 100 && fading.shine == nil)
        #expect(WidgetLook.make(pb, at: t + 3.1, settings: settings).main == "3.1")   // back to the clock
        var calm = settings
        calm.calm = true
        let quiet = WidgetLook.make(pb, at: t + 0.12, settings: calm)
        #expect(quiet.mint == 0 && quiet.scale == 1000 && quiet.shine == nil && quiet.badge == "NEW PB")
    }

    @Test func modulesFollowTheSettings() {
        var s = settings
        s.showBestChip = false
        s.showGhostBar = false
        let look = WidgetLook.make(race, at: end + 4, settings: s)
        #expect(look.chip == nil && look.bar == nil)
        s.layout = .extended
        #expect(WidgetLook.make(race, at: end + 4, settings: s).stats.map(\.key) == ["AVG", "BEST 3", "SPREAD", "VS PB", "PACK"])
        s.showPack = false
        #expect(WidgetLook.make(race, at: end + 4, settings: s).stats.count == 4)
    }

    @Test func everyLookRendersAtItsPaneSize() {
        for (_, race, t, s) in WidgetSamples.states() {
            let look = WidgetLook.make(race, at: t, settings: s)
            let img = LapWidgetRenderer.render(look)
            let size = LapWidgetRenderer.paneSize(look.mode)
            #expect(img.width == size.width && img.height == size.height)
            #expect(img.alpha(2, 2) == 0)                       // the clear margin
            let opaque = (0..<img.width * img.height).filter { img.pixels[$0 * 4 + 3] == 255 }.count
            #expect(opaque > 300)                                // text drawn
        }
        let done = LapRace.flown(WidgetDemo.laps, total: 5, pbBefore: 12.48)
        let summary = WidgetLook.make(done, at: 100, settings: settings)
        #expect(summary.mode == .summary && summary.summary?.newPB == true)
        // Between the last lap's moment and the summary, the last lap stays up (no stopped clock).
        let held = WidgetLook.make(done, at: WidgetDemo.laps.reduce(0, +) + 1.8, settings: settings)
        #expect(held.mode == .standard && held.main == "12.84" && held.kicker == "LAP 5/5")
    }
}

/// The sender against the fake bridge over loopback.
@Suite(.serialized) struct WidgetSenderTests {
    private func waitUntil(_ timeout: Double = 5, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func movesAndResizesThePaneLive() async throws {
        let port = UInt16.random(in: 43000...48000)
        let bridge = try FakeBridge(port: port)
        let lock = NSLock()
        var panes = [Pane?]()
        bridge.onShown = { _, pane in lock.withLock { panes.append(pane) } }
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(100))
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        let sender = WidgetSender(client: client)
        try await sender.start(race: LapRace(total: 5, pbBefore: 12.48), guiOpacity: nil)
        try await waitUntil { lock.withLock { !panes.isEmpty } }
        #expect(sender.pane.x == 640 && sender.pane.y == 40 && sender.pane.width == 640)

        var s = WidgetSettings()
        s.placement.anchor = .bottomRight
        sender.apply(s)
        try await waitUntil { sender.pane.x == 1240 && sender.pane.y == 864 }
        #expect(sender.pane.x == 1240 && sender.pane.y == 864)

        s.layout = .compact
        sender.apply(s)
        try await waitUntil { sender.pane.width == 400 }
        #expect(sender.pane == Pane(x: 1480, y: 960, width: 400, height: 80))
        try await waitUntil { lock.withLock { panes.last??.width == 400 } }
        #expect(lock.withLock { panes.last??.width } == 400)
        #expect(sender.reconfigures == 1)
        sender.stop()
        client.quit()
    }
}
