import Foundation
import GoggleOSD
import Observation

/// The lap widget's settings (saved), the preview's state, and a test that flies the sample race in the goggles.
/// Settings changed during the test go to the goggles at once: a new spot moves the pane, a new layout resizes it.
@Observable @MainActor
final class WidgetModel {
    enum Phase: Equatable {
        case off
        case starting(String)
        case live
        case failed(String)
    }

    /// What the preview shows.
    enum Preview: String, CaseIterable, Identifiable {
        case racing, pb, summary
        var id: Self { self }
        var label: String {
            switch self {
            case .racing: return "Racing"
            case .pb: return "New PB"
            case .summary: return "Summary"
            }
        }
    }

    /// How much of DJI's own screen shows over the widget during the test. Its plane is above ours: with no video
    /// link (no air unit) it is opaque black plus its OSD and hides the widget, so the bench needs it hidden or half.
    enum GogglesUI: String, CaseIterable, Identifiable {
        case hidden, half, shown
        var id: Self { self }
        var label: String {
            switch self {
            case .hidden: return "Hidden"
            case .half: return "Half"
            case .shown: return "Shown"
            }
        }
        var alpha: UInt32 {
            switch self {
            case .hidden: return 0
            case .half: return 128
            case .shown: return 255
            }
        }
    }

    var settings = WidgetSettings() { didSet { save(); sender?.apply(settings) } }
    var gogglesUI = GogglesUI.shown { didSet { UserDefaults.standard.set(gogglesUI.rawValue, forKey: "widgetGogglesUI") } }
    var showZones = true { didSet { UserDefaults.standard.set(showZones, forKey: "widgetShowZones") } }
    var preview = Preview.racing
    var phase = Phase.off
    var log: [String] = []

    private var link: GogglesLink?
    private var sender: WidgetSender?
    private var loop: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "widgetSettings"), let saved = try? JSONDecoder().decode(WidgetSettings.self, from: data) {
            settings = saved
        }
        if d.object(forKey: "widgetShowZones") != nil { showZones = d.bool(forKey: "widgetShowZones") }
        if let ui = d.string(forKey: "widgetGogglesUI").flatMap(GogglesUI.init) { gogglesUI = ui }
    }

    var isLive: Bool { phase == .live }
    var isBusy: Bool { if case .starting = phase { return true }; return false }

    func reset() {
        let keepZones = showZones
        settings = WidgetSettings()
        showZones = keepZones
    }

    // MARK: Preview

    /// The pane the preview draws at `time` (seconds): the sample race, frozen or, for the PB, looping.
    func previewLook(at time: Double) -> WidgetLook {
        let laps = WidgetDemo.laps, pb = WidgetDemo.pbBefore
        switch preview {
        case .racing:
            let race = LapRace.flown(Array(laps.prefix(3)), total: 5, pbBefore: pb, packLeft: 3)
            return WidgetLook.make(race, at: laps.prefix(3).reduce(0, +) + 9.1, settings: settings)
        case .pb:
            let race = LapRace.flown(Array(laps.prefix(4)), total: 5, pbBefore: pb, packLeft: 2)
            return WidgetLook.make(race, at: laps.prefix(4).reduce(0, +) + time.truncatingRemainder(dividingBy: 4.2), settings: settings)
        case .summary:
            return WidgetLook.make(.flown(laps, total: 5, pbBefore: pb), at: 1000, settings: settings)
        }
    }

    /// The pane's size and top-left corner on the panel for the preview's state.
    var previewPane: (x: Int, y: Int, width: Int, height: Int) {
        let size = settings.paneSize(summary: preview == .summary)
        let o = settings.placement.origin(width: size.width, height: size.height)
        return (o.x, o.y, size.width, size.height)
    }

    /// The pane at another spot, for the preview's other slots.
    func pane(at anchor: WidgetAnchor) -> (x: Int, y: Int, width: Int, height: Int) {
        let size = settings.paneSize(summary: preview == .summary)
        var placement = settings.placement
        placement.anchor = anchor
        let o = placement.origin(width: size.width, height: size.height)
        return (o.x, o.y, size.width, size.height)
    }

    var djiOverlap: [DJIOSDZone] {
        let p = previewPane
        return DJIOSDZone.overlapping(paneX: p.x, paneY: p.y, width: p.width, height: p.height)
    }

    // MARK: Test in the goggles

    func startTest() async {
        guard !isBusy, !isLive else { return }
        phase = .starting("Checking the goggles…")
        log.removeAll()
        // Same switch as the room: `defaults write com.overlapfpv.goggleroom bridgeHost 127.0.0.1` for fake-bridge.
        let d = UserDefaults.standard
        let host = d.string(forKey: "bridgeHost")
        let port = UInt16(exactly: d.integer(forKey: "bridgePort")).flatMap { $0 == 0 ? nil : $0 } ?? BridgeProtocol.defaultPort
        do {
            let link = try await Task.detached {
                try GogglesLink.open(host: host, port: port, headTracking: false) { line in Task { @MainActor in self.note(line) } }
            }.value
            self.link = link
            phase = .starting("Connecting…")
            _ = try await link.client.connect()
            link.client.onClose = { error in
                Task { @MainActor in await self.ended("The goggles closed the connection" + (error.map { " (\($0))" } ?? "") + ".") }
            }
            let sender = WidgetSender(client: link.client, settings: settings)
            sender.log = { line in Task { @MainActor in self.note(line) } }
            try await sender.start(guiOpacity: gogglesUI.alpha)
            self.sender = sender
            phase = .live
            loop = Task.detached {
                while !Task.isCancelled {
                    do { try await WidgetDemo.fly(sender, log: { _ in }) } catch { break }
                }
            }
        } catch {
            await ended("\(error)")
        }
    }

    func stopTest() async {
        guard sender != nil || link != nil else { return }
        phase = .starting("Stopping…")
        await ended(nil)
    }

    private func ended(_ problem: String?) async {
        loop?.cancel()
        loop = nil
        if let sender { self.sender = nil; sender.stop() }
        if let link {
            self.link = nil
            link.client.onClose = nil
            link.client.quit()
            await Task.detached { link.close() }.value
        }
        phase = problem.map { .failed($0) } ?? .off
    }

    private func note(_ line: String) {
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
        if case .starting = phase, !line.hasPrefix(" ") { phase = .starting(line) }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "widgetSettings")
    }
}
