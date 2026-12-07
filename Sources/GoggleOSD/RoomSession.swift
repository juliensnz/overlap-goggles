import CoreGraphics
import Foundation
import ScreenCaptureKit

/// A Mac window that can go into the room.
public struct RoomWindow: Equatable, Hashable, Sendable {
    public var id: CGWindowID
    public var app: String
    public var title: String
    public var pid: pid_t
    /// "App: title", what `findWindow` matches and the app remembers windows by.
    public var name: String { "\(app): \(title)" }

    public init(id: CGWindowID, app: String, title: String, pid: pid_t) {
        (self.id, self.app, self.title, self.pid) = (id, app, title, pid)
    }
}

extension ScreenSource {
    /// On-screen app windows big enough to read, largest first, without `excludingPid`'s (the manager's own).
    public static func listWindows(excludingPid: pid_t? = nil) async throws -> [RoomWindow] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        return content.windows
            .filter { $0.windowLayer == 0 && $0.frame.width >= 200 && $0.frame.height >= 150 }
            .filter { excludingPid == nil || $0.owningApplication?.processID != excludingPid }
            .sorted { $0.frame.width * $0.frame.height > $1.frame.width * $1.frame.height }
            .map { RoomWindow(id: $0.windowID, app: $0.owningApplication?.applicationName ?? "?", title: $0.title ?? "",
                              pid: $0.owningApplication?.processID ?? 0) }
    }

    /// The window with this id, if it is still on screen.
    public static func window(id: CGWindowID) async throws -> SCWindow? {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows.first { $0.windowID == id }
    }
}

/// The goggles end of a room: setup checks, the bridge launched with head tracking, and a client on USB bulk (or TCP
/// to a bridge already listening, such as `goggle-osd fake-bridge`). Blocking (adb): call it off the main thread.
public final class GogglesLink {
    public let client: BridgeClient
    private let launcher: BridgeLauncher?

    private init(client: BridgeClient, launcher: BridgeLauncher?) { (self.client, self.launcher) = (client, launcher) }

    public enum Transport: Sendable { case usb, tcp }

    public static func open(transport: Transport = .usb, host: String? = nil, port: UInt16 = BridgeProtocol.defaultPort,
                            serial: String? = nil, headTracking: Bool = true,
                            log: @escaping (String) -> Void) throws -> GogglesLink {
        if let host { return GogglesLink(client: BridgeClient(host: host, port: port), launcher: nil) }
        var o = GogglesSetup.Options()
        o.serial = serial
        let setup = GogglesSetup(options: o)
        setup.log = log
        guard setup.prepare().ready, let adb = setup.adb else { throw GogglesLinkError.notReady(setup.report.text) }
        let l = BridgeLauncher(adb: adb, runner: ProcessRunner(), port: port, arhomeBefore: setup.arhomeBefore)
        l.headTracking = headTracking
        l.log = log
        do { try l.launch() } catch { l.stop(); throw error }
        switch transport {
        case .tcp:
            return GogglesLink(client: BridgeClient(host: "127.0.0.1", port: port), launcher: l)
        case .usb:
            do { return GogglesLink(client: BridgeClient(usb: try USBBulkPipe(serial: serial)), launcher: l) } catch { l.stop(); throw error }
        }
    }

    /// After the client quit: forward removed, bridge gone, `dji_arhome` back. Blocking.
    public func close() { launcher?.stop() }
}

public enum GogglesLinkError: Error, CustomStringConvertible {
    case notReady(String)
    public var description: String {
        switch self { case .notReady(let report): return "The goggles are not ready:\n\(report)" }
    }
}

/// A running room the manager app changes live: windows in, out, reordered or resized, and the gap, without
/// restarting the bridge or the encoder (the Mac draws the whole view every frame anyway).
public final class RoomSession {
    public struct Item: Equatable, Sendable {
        public var windowID: CGWindowID
        public var name: String
        public var width: Int, height: Int
        public init(windowID: CGWindowID, name: String, width: Int, height: Int) {
            (self.windowID, self.name, self.width, self.height) = (windowID, name, width, height)
        }
        var key: String { String(windowID) }
    }

    public let client: BridgeClient
    public var pixelsPerDegree = 49.5
    public var leadMs = 40.0
    public var bitRate = 20_000_000
    public var captureFps = 60
    public var log: ((String) -> Void)?
    /// The predicted view direction, 15 times a second at most (for the UI).
    public var onView: ((Double, Double) -> Void)?
    /// Focus follows the head: the window you rest your eyes on (`GazeFocus`) gets reported here, on a background
    /// queue, so the Mac can give it the keyboard and pointer. Outlined in the goggles while it has focus.
    public var onFocus: ((CGWindowID) -> Void)?
    public var gazeFocus = true {
        didSet { if !gazeFocus { gazeLock.withLock { gaze.reset() }; streamer?.setFocus(id: nil) } }
    }
    /// The bridge closed the session (Back on the goggles, cable out, bridge crash).
    public var onClosed: ((Error?) -> Void)?

    private var streamer: RoomStreamer?
    private var captures: [String: (item: Item, source: ScreenSource)] = [:]
    private var gapDegrees = 4.0
    private let poseLock = NSLock()
    private var poses = 0
    private var lastViewAt = 0.0
    private var posesSince = Date.timeIntervalSinceReferenceDate
    private var stopping = false
    private let gazeLock = NSLock()
    private var gaze = GazeFocus()
    private var gazeRoom: (layout: RoomLayout, ids: [String])?

    public init(client: BridgeClient) { self.client = client }

    public static func layout(_ items: [Item], gapDegrees: Double, pixelsPerDegree: Double = 49.5) -> RoomLayout {
        RoomLayout(sizes: items.map { ($0.width, $0.height) }, gapDegrees: gapDegrees, pixelsPerDegree: pixelsPerDegree)
    }

    public func start(items: [Item], gapDegrees: Double, guiOpacity: UInt32? = nil) async throws {
        self.gapDegrees = gapDegrees
        client.onClose = { [weak self] error in
            guard let self, !self.stopping else { return }
            self.onClosed?(error)
        }
        let info = try await client.connect()
        log?("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight)")
        let streamer = RoomStreamer(client: client, layout: Self.layout(items, gapDegrees: gapDegrees, pixelsPerDegree: pixelsPerDegree),
                                    ids: items.map(\.key))
        streamer.log = log
        var predictor = PosePredictor(leadMs: leadMs)
        streamer.onPose = { [weak self, weak streamer] yaw, pitch, _, deviceUs in
            let pose = predictor.update(yaw: yaw, pitch: pitch, deviceUs: deviceUs)
            streamer?.look(yaw: pose.yaw, pitch: pose.pitch)
            guard let self else { return }
            self.follow(yaw: pose.yaw, pitch: pose.pitch, streamer: streamer)
            let now = Date.timeIntervalSinceReferenceDate
            let tell = self.poseLock.withLock { () -> Bool in
                self.poses += 1
                guard now - self.lastViewAt >= 1.0 / 15 else { return false }
                self.lastViewAt = now
                return true
            }
            if tell { self.onView?(pose.yaw, pose.pitch) }
        }
        try await streamer.start(bitRate: bitRate, guiOpacity: guiOpacity)
        self.streamer = streamer
        await update(items: items, gapDegrees: gapDegrees)
        client.setHeadTracking(true)
    }

    /// The room as it should be now. Captures start for new windows, stop for removed ones, restart for resized ones.
    public func update(items: [Item], gapDegrees: Double) async {
        guard let streamer else { return }
        self.gapDegrees = gapDegrees
        let wanted = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for (key, c) in captures where wanted[key].map({ $0.width != c.item.width || $0.height != c.item.height }) ?? true {
            await c.source.stop()
            captures[key] = nil
        }
        let layout = Self.layout(items, gapDegrees: gapDegrees, pixelsPerDegree: pixelsPerDegree)
        streamer.setRoom(layout, ids: items.map(\.key))
        gazeLock.withLock {
            // Same windows in the same places: keep the focus. Anything else: the next look decides.
            if gazeRoom?.ids != items.map(\.key) || gazeRoom?.layout.slots != layout.slots { gaze.reset() }
            gazeRoom = (layout, items.map(\.key))
        }
        for item in items where captures[item.key] == nil {
            do {
                guard let window = try await ScreenSource.window(id: item.windowID) else {
                    log?("“\(item.name)” is no longer on screen")
                    continue
                }
                let source = ScreenSource(width: item.width, height: item.height, fps: captureFps, window: window, name: item.name)
                let key = item.key
                try await source.start { [weak streamer] in streamer?.picture(id: key, $0) }
                captures[key] = (item, source)
            } catch {
                log?("cannot capture “\(item.name)”: \(error)")
            }
        }
    }

    public func recenter() { client.recenter() }

    private func follow(yaw: Double, pitch: Double, streamer: RoomStreamer?) {
        guard gazeFocus else { return }
        let now = Date.timeIntervalSinceReferenceDate
        let key = gazeLock.withLock { () -> String? in
            guard let room = gazeRoom, let slot = gaze.update(yaw: yaw, pitch: pitch, layout: room.layout, now: now) else { return nil }
            return room.ids[slot]
        }
        guard let key, let id = CGWindowID(key) else { return }
        streamer?.setFocus(id: key)
        onFocus?(id)
    }

    /// Since the last call; `posesPerSecond` is the head-pose rate.
    public func takeStats() -> (room: RoomStats, posesPerSecond: Double)? {
        guard let streamer else { return nil }
        let now = Date.timeIntervalSinceReferenceDate
        let rate = poseLock.withLock { () -> Double in
            defer { (self.poses, self.posesSince) = (0, now) }
            return Double(self.poses) / max(now - self.posesSince, 0.001)
        }
        return (streamer.takeStats(), rate)
    }

    /// Captures off, head tracking off, the bridge asked to quit.
    public func stop() async {
        stopping = true
        for c in captures.values { await c.source.stop() }
        captures.removeAll()
        client.setHeadTracking(false)
        client.quit()
        try? await Task.sleep(for: .milliseconds(300))
        streamer = nil
    }
}
