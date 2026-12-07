import AppKit
import Foundation
import GoggleOSD
import Observation

/// Capture sizes a window can have in the room (panel pixels; ≈ 49.5 px per degree).
enum RoomSize: String, CaseIterable, Codable, Identifiable {
    case small, medium, large
    var id: Self { self }
    var pixels: (width: Int, height: Int) {
        switch self {
        case .small: return (960, 540)
        case .medium: return (1280, 720)
        case .large: return (1920, 1080)
        }
    }
    var label: String { "\(pixels.width)×\(pixels.height)" }
}

/// A window in the room. `windowID` is nil while it is not on screen (closed, or not found again after a relaunch).
struct RoomEntry: Identifiable, Equatable, Codable {
    var id = UUID()
    var windowID: CGWindowID?
    var app: String
    var title: String
    var size: RoomSize = .medium
    var name: String { "\(app): \(title)" }
}

@Observable @MainActor
final class RoomModel {
    enum Phase: Equatable {
        case off
        case starting(String)
        case live
        case failed(String)
    }

    var windows: [RoomWindow] = []
    var room: [RoomEntry] = [] { didSet { save() } }
    var selected: RoomEntry.ID?
    var gap: Double = 4 { didSet { save(); push() } }
    var phase: Phase = .off
    var permissionProblem: String?
    /// The predicted view direction while live (degrees).
    var yaw = 0.0
    var pitch = 0.0
    var stats: RoomStats?
    var posesPerSecond = 0.0
    var log: [String] = []
    /// Looking at a window gives it the keyboard; and the pointer, with `pointerFollows`.
    var focusFollowsGaze = true { didSet { save(); session?.gazeFocus = focusFollowsGaze } }
    var pointerFollows = true { didSet { save() } }
    /// The window that has focus from your gaze (outlined in the goggles and the strip).
    var gazeFocused: CGWindowID?
    var accessibilityTrusted = WindowFocuser.trusted

    let pixelsPerDegree = 49.5
    let fov = 38.8
    private var link: GogglesLink?
    private var session: RoomSession?
    private var updates: Task<Void, Never>?
    private var statsTimer: Timer?
    /// Keeps App Nap off while live: with the window in the background (you're wearing the goggles) macOS would
    /// otherwise throttle the pose → draw → encode loop.
    private var activity: NSObjectProtocol?

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "room"), let saved = try? JSONDecoder().decode([RoomEntry].self, from: data) {
            room = saved.map { var e = $0; e.windowID = nil; return e }   // window ids don't survive a relaunch
        }
        if d.object(forKey: "gap") != nil { gap = d.double(forKey: "gap") }
        if d.object(forKey: "focusFollowsGaze") != nil { focusFollowsGaze = d.bool(forKey: "focusFollowsGaze") }
        if d.object(forKey: "pointerFollows") != nil { pointerFollows = d.bool(forKey: "pointerFollows") }
    }

    var isLive: Bool { phase == .live }
    var isBusy: Bool { if case .starting = phase { return true }; return false }

    // MARK: Windows

    func refreshWindows() async {
        do {
            windows = try await ScreenSource.listWindows(excludingPid: ProcessInfo.processInfo.processIdentifier)
            permissionProblem = nil
        } catch {
            permissionProblem = "Goggle Room needs Screen Recording permission to see your windows. "
                + "Allow it in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen the app."
            return
        }
        // Find the room's windows again: same id, else the same "App: title", else the only window of that app left.
        let ids = Set(windows.map(\.id))
        var changed = false
        var updated = room
        for i in updated.indices {
            if let id = updated[i].windowID, ids.contains(id) { continue }
            let taken = Set(updated.compactMap(\.windowID)).intersection(ids)
            let free = windows.filter { !taken.contains($0.id) }
            let match = free.first { $0.name == updated[i].name }
                ?? { let same = free.filter { $0.app == updated[i].app }; return same.count == 1 ? same[0] : nil }()
            if updated[i].windowID != match?.id {
                updated[i].windowID = match?.id
                if let match { updated[i].title = match.title }
                changed = true
            }
        }
        if changed { room = updated; push() }
    }

    func entry(for window: RoomWindow) -> RoomEntry? { room.first { $0.windowID == window.id } }

    func toggle(_ window: RoomWindow) {
        if let e = entry(for: window) {
            remove(e.id)
        } else {
            let e = RoomEntry(windowID: window.id, app: window.app, title: window.title)
            room.append(e)
            selected = e.id
            push()
        }
    }

    func remove(_ id: RoomEntry.ID) {
        room.removeAll { $0.id == id }
        if selected == id { selected = nil }
        push()
    }

    func move(_ id: RoomEntry.ID, by delta: Int) {
        guard let i = room.firstIndex(where: { $0.id == id }), room.indices.contains(i + delta) else { return }
        room.swapAt(i, i + delta)
        push()
    }

    func setSize(_ size: RoomSize, for id: RoomEntry.ID) {
        guard let i = room.firstIndex(where: { $0.id == id }), room[i].size != size else { return }
        room[i].size = size
        push()
    }

    // MARK: Layout (the strip and the goggles use the same one)

    /// The room's windows that are on screen: the only ones in the goggles, and in the strip.
    var placed: [RoomEntry] { room.filter { $0.windowID != nil } }
    /// Room windows not on screen now (closed, or not found again after a relaunch): kept, and back when they are.
    var missing: [RoomEntry] { room.filter { $0.windowID == nil } }

    var layout: RoomLayout {
        RoomLayout(sizes: placed.map { $0.size.pixels }, gapDegrees: gap, pixelsPerDegree: pixelsPerDegree)
    }

    /// The angle of a window's centre, "+26°".
    func angle(of id: RoomEntry.ID) -> String {
        guard let i = placed.firstIndex(where: { $0.id == id }) else { return "" }
        let yaw = Int(layout.slots[i].yaw.rounded())
        return (yaw > 0 ? "+" : yaw < 0 ? "−" : "") + "\(abs(yaw))°"
    }

    private var items: [RoomSession.Item] {
        room.compactMap { e in
            e.windowID.map { RoomSession.Item(windowID: $0, name: e.name, width: e.size.pixels.width, height: e.size.pixels.height) }
        }
    }

    private func push() {
        guard let session, isLive else { return }
        let items = self.items, gap = self.gap, previous = updates
        updates = Task {
            await previous?.value
            await session.update(items: items, gapDegrees: gap)
        }
    }

    // MARK: Goggles

    func start() async {
        guard !isBusy, !isLive else { return }
        phase = .starting("Checking the goggles…")
        log.removeAll()
        // A bridge already listening (goggle-osd fake-bridge), for testing without goggles:
        // `defaults write com.overlapfpv.goggleroom bridgeHost 127.0.0.1` (and `bridgePort`); delete it to go back.
        let d = UserDefaults.standard
        let host = d.string(forKey: "bridgeHost")
        let port = UInt16(exactly: d.integer(forKey: "bridgePort")).flatMap { $0 == 0 ? nil : $0 } ?? BridgeProtocol.defaultPort
        do {
            let link = try await Task.detached {
                try GogglesLink.open(host: host, port: port) { line in Task { @MainActor in self.note(line) } }
            }.value
            self.link = link
            phase = .starting("Starting the room…")
            let session = RoomSession(client: link.client)
            session.log = { line in Task { @MainActor in self.note(line) } }
            session.onView = { yaw, pitch in Task { @MainActor in (self.yaw, self.pitch) = (yaw, pitch) } }
            session.gazeFocus = focusFollowsGaze
            session.onFocus = { id in Task { @MainActor in self.focusFromGaze(id) } }
            session.onClosed = { error in
                Task { @MainActor in await self.ended("The goggles closed the room" + (error.map { " (\($0))" } ?? "") + ".") }
            }
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
                                                             reason: "Streaming the room to the goggles")
            try await session.start(items: items, gapDegrees: gap)
            self.session = session
            phase = .live
            statsTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                Task { @MainActor in
                    guard let s = self.session?.takeStats() else { return }
                    (self.stats, self.posesPerSecond) = (s.room, s.posesPerSecond)
                }
            }
        } catch {
            await ended("\(error)")
        }
    }

    func stop() async {
        guard let session else { return }
        self.session = nil
        phase = .starting("Stopping…")
        await session.stop()
        await ended(nil)
    }

    func recenter() { session?.recenter() }

    private func focusFromGaze(_ id: CGWindowID) {
        guard isLive, focusFollowsGaze, let w = windows.first(where: { $0.id == id }) else { return }
        gazeFocused = id
        WindowFocuser.focus(windowID: id, pid: w.pid, movePointer: pointerFollows)
    }

    func refreshAccessibility() { accessibilityTrusted = WindowFocuser.trusted }

    private func ended(_ problem: String?) async {
        statsTimer?.invalidate()
        statsTimer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        if let session { self.session = nil; await session.stop() }
        if let link {
            self.link = nil
            await Task.detached { link.close() }.value
        }
        (stats, yaw, pitch, gazeFocused) = (nil, 0, 0, nil)
        phase = problem.map { .failed($0) } ?? .off
    }

    private func note(_ line: String) {
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
        if case .starting = phase, !line.hasPrefix(" ") { phase = .starting(line) }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(room), forKey: "room")
        UserDefaults.standard.set(gap, forKey: "gap")
        UserDefaults.standard.set(focusFollowsGaze, forKey: "focusFollowsGaze")
        UserDefaults.standard.set(pointerFollows, forKey: "pointerFollows")
    }
}
