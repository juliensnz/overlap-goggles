import CoreVideo
import Foundation

/// Full-view canvas: every head pose redraws what the viewer would see of the room (all windows, partly visible ones
/// included) and sends it as full-panel video (VIDEO0, no pane). The picture never moves on the goggles, so there is
/// no keyframe per move; the cost is that head motion goes through draw → encode → decode, hidden by prediction.
public final class RoomStreamer {
    public let client: BridgeClient
    /// The room as drawn now; `setRoom` changes it while streaming (on the room queue).
    public private(set) var layout: RoomLayout
    public var onPose: ((Float, Float, Float, UInt64) -> Void)?
    public var log: ((String) -> Void)?
    private let renderer = RoomRenderer()
    private let queue = DispatchQueue(label: "goggle-osd.room")
    private var encoder: LiveH264Encoder?
    /// One id per slot, in layout order; pictures are kept by id so a reorder keeps them.
    private var ids: [String]
    private var pictures: [String: CVPixelBuffer] = [:]
    private var focusedID: String?
    private var view = (yaw: 0.0, pitch: 0.0)
    private var drawn: (yaw: Double, pitch: Double)?
    private var dirty = true
    private var needKey = true
    private var lastDrawAt = 0.0, lastKeyAt = -1.0
    private var retryScheduled = false
    /// 1080p at 60 fps is H.264 level 4.2, which the goggles decode. At 100 fps VideoToolbox picks level 5.1 and the
    /// goggles' decoder stalls on the first frame (seen on the device), so the view is drawn 60 times a second at most.
    public static let maxFps = 60
    private let statsLock = NSLock()
    private var renders = 0, keys = 0, bytes = 0, shown = 0, dropped = 0
    private var encodeMs = [Double](), drawnToShownMs = [Double]()
    private var since = Date()

    public init(client: BridgeClient, layout: RoomLayout, ids: [String]? = nil) {
        self.client = client
        self.layout = layout
        self.ids = ids ?? layout.slots.indices.map(String.init)
    }

    public func start(bitRate: Int, guiOpacity: UInt32? = nil) async throws {
        client.onEvent = { [weak self] e in self?.handle(e) }
        try await client.configure(Configure(codec: .h264, pane: nil))   // full panel, VIDEO0
        if let guiOpacity, guiOpacity > 0 { try await client.setGuiAlpha(guiOpacity) }
        let e = try LiveH264Encoder(width: renderer.width, height: renderer.height, bitRate: bitRate, fps: Self.maxFps)
        e.onOutput = { [weak self] au, pts, seconds in
            guard let self else { return }
            self.client.sendVideo(au, ptsUs: pts)
            self.statsLock.withLock {
                self.bytes += au.bytes.count
                if au.key { self.keys += 1 }
                self.encodeMs.append(seconds * 1000)
            }
            self.queue.async { self.pump() }   // the encoder is free again: draw the newest view
        }
        e.onDrop = { [weak self] _ in self?.statsLock.withLock { self?.dropped += 1 } }
        e.onError = { [weak self] err in self?.log?("encode: \(err)") }
        queue.sync { encoder = e }
    }

    /// The newest frame of slot `index` (ids left to their default, the slot's index).
    public func picture(_ index: Int, _ buffer: CVPixelBuffer) { picture(id: String(index), buffer) }

    public func picture(id: String, _ buffer: CVPixelBuffer) {
        queue.async {
            guard self.ids.contains(id) else { return }   // a window taken out while its frame was on the way
            self.pictures[id] = buffer
            self.dirty = true
            self.pump()
        }
    }

    /// Outlines this window (the one with the Mac's keyboard and pointer); nil for none.
    public func setFocus(id: String?) {
        queue.async {
            guard self.focusedID != id else { return }
            self.focusedID = id
            self.dirty = true
            self.pump()
        }
    }

    /// New windows, order, sizes or gap while streaming: nothing restarts, the next frame draws the new room.
    public func setRoom(_ layout: RoomLayout, ids: [String]) {
        queue.async {
            self.layout = layout
            self.ids = ids
            self.pictures = self.pictures.filter { ids.contains($0.key) }
            self.dirty = true
            self.pump()
        }
    }

    public func look(yaw: Double, pitch: Double) {
        queue.async {
            self.view = (yaw, pitch)
            self.pump()
        }
    }

    /// Latest wins: one frame in the encoder at most, so nothing queues and every frame is the newest view.
    private func pump() {
        guard let encoder, encoder.inFlight == 0 else { return }
        let ppd = layout.pixelsPerDegree
        let moved = drawn.map { abs($0.yaw - view.yaw) * ppd >= 0.5 || abs($0.pitch - view.pitch) * ppd >= 0.5 } ?? true
        guard dirty || moved || needKey else { return }
        let now = Date.timeIntervalSinceReferenceDate
        let wait = lastDrawAt + 1 / Double(Self.maxFps) - now
        if wait > 0 {
            if !retryScheduled {
                retryScheduled = true
                queue.asyncAfter(deadline: .now() + wait) { self.retryScheduled = false; self.pump() }
            }
            return
        }
        lastDrawAt = now
        if needKey { lastKeyAt = now }
        do {
            let pts = BridgeClient.monotonicUs()
            let frame = try renderer.render(layout, pictures: ids.map { pictures[$0] }, yaw: view.yaw, pitch: view.pitch,
                                            focused: focusedID.flatMap { ids.firstIndex(of: $0) })
            encoder.encode(frame, ptsUs: pts, forceKey: needKey)
            (needKey, dirty, drawn) = (false, false, view)
            statsLock.withLock { renders += 1 }
        } catch {
            log?("render: \(error)")
        }
    }

    private func handle(_ event: BridgeMessage) {
        switch event {
        case .frame(let f):
            statsLock.withLock {
                shown += 1
                if let offset = client.clockOffsetUs {
                    drawnToShownMs.append(Double(Int64(bitPattern: f.shownUs) - offset - Int64(bitPattern: f.ptsUs)) / 1000)
                }
            }
        case .pose(let yaw, let pitch, let roll, let us):
            onPose?(yaw, pitch, roll, us)
        case .keyRequest:
            queue.async { self.requestKey() }
        case .log(let line):
            log?("bridge: \(line)")
            if line.contains("keyframe") || line.contains("overflow") { queue.async { self.requestKey() } }
        default:
            break
        }
    }

    /// One keyframe per 300 ms at most: a decoder in trouble logs on every frame, and a keyframe for each only
    /// makes the jam worse.
    private func requestKey() {
        guard Date.timeIntervalSinceReferenceDate - lastKeyAt >= 0.3 else { return }
        needKey = true
        pump()
    }

    /// Since the last call: frames drawn, encode time, drawn → shown on the goggles (the bridge's Frame reports,
    /// corrected with the ping clock offset), bit rate.
    public func takeStats() -> RoomStats {
        statsLock.withLock {
            let dt = max(Date().timeIntervalSince(since), 0.001)
            func q(_ v: [Double], _ p: Double) -> Double? {
                let s = v.sorted()
                return s.isEmpty ? nil : s[min(Int(Double(s.count) * p), s.count - 1)]
            }
            let stats = RoomStats(drawnPerSecond: Double(renders) / dt, shownPerSecond: Double(shown) / dt,
                                  encodeMsP50: q(encodeMs, 0.5), drawnToShownMsP50: q(drawnToShownMs, 0.5),
                                  drawnToShownMsP95: q(drawnToShownMs, 0.95), mbps: Double(bytes) * 8 / dt / 1e6,
                                  keyframes: keys, dropped: dropped)
            (renders, keys, bytes, shown, dropped, since) = (0, 0, 0, 0, 0, Date())
            encodeMs.removeAll()
            drawnToShownMs.removeAll()
            return stats
        }
    }

    public func report() -> String {
        let s = takeStats()
        func ms(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "-" }
        return String(format: "view: drawn %.0f/s, shown %.0f/s, ", s.drawnPerSecond, s.shownPerSecond)
            + "encode p50 \(ms(s.encodeMsP50)) ms, drawn→shown p50 \(ms(s.drawnToShownMsP50)) p95 \(ms(s.drawnToShownMsP95)) ms, "
            + String(format: "%.1f Mbit/s, %d keyframes", s.mbps, s.keyframes)
            + (s.dropped > 0 ? ", \(s.dropped) dropped by rate control" : "")
    }
}

public struct RoomStats: Equatable, Sendable {
    public var drawnPerSecond: Double
    public var shownPerSecond: Double
    public var encodeMsP50: Double?
    public var drawnToShownMsP50: Double?
    public var drawnToShownMsP95: Double?
    public var mbps: Double
    public var keyframes: Int
    public var dropped: Int
}

/// `goggle-osd room`: several Mac windows side by side around the viewer, seen through the goggles.
public enum RoomTest {
    public struct Options {
        public var windows: [String] = []
        public var width = 1280, height = 720
        public var gapDegrees = 4.0
        public var fps = 60
        public var seconds = 120.0
        public var leadMs = 40.0
        public var pixelsPerDegree = 49.5
        public var bitRate = 20_000_000
        public var guiOpacity: UInt32?
        public init() {}
    }

    public static func run(client: BridgeClient, options o: Options, log: @escaping (String) -> Void = { print($0) }) async throws {
        // Windows first: a missing one or no capture permission stops here, before the bridge is used.
        var taken = Set<CGWindowID>()
        var sources = [ScreenSource]()
        for query in o.windows {
            let (window, name) = try await ScreenSource.findWindow(query, excluding: taken)
            taken.insert(window.windowID)
            sources.append(ScreenSource(width: o.width, height: o.height, fps: o.fps, window: window, name: name))
        }
        let info = try await client.connect()
        log("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight) flags \(info.flags.rawValue)")
        let layout = RoomLayout(sizes: Array(repeating: (o.width, o.height), count: sources.count),
                                gapDegrees: o.gapDegrees, pixelsPerDegree: o.pixelsPerDegree)
        let room = RoomStreamer(client: client, layout: layout)
        room.log = log
        let stats = PinTest.Stats()
        var predictor = PosePredictor(leadMs: o.leadMs)
        room.onPose = { yaw, pitch, _, deviceUs in
            let pose = predictor.update(yaw: yaw, pitch: pitch, deviceUs: deviceUs)
            let ageUs = client.clockOffsetUs.map { Int64(bitPattern: BridgeClient.monotonicUs()) - (Int64(bitPattern: deviceUs) - $0) }
            stats.pose(yaw: pose.yaw, pitch: pose.pitch, edge: false, ageUs: ageUs)
            room.look(yaw: pose.yaw, pitch: pose.pitch)
        }
        try await room.start(bitRate: o.bitRate, guiOpacity: o.guiOpacity)
        for (i, source) in sources.enumerated() {
            try await source.start { room.picture(i, $0) }
            log(String(format: "  %+.0f°: %@", layout.slots[i].yaw, source.what))
        }
        client.setHeadTracking(true)
        log("\(sources.count) windows around you, full-view video at \(o.bitRate / 1_000_000) Mbit/s, prediction \(Int(o.leadMs)) ms "
            + "(OK recentres on the middle)")

        let start = Date()
        while Date().timeIntervalSince(start) < o.seconds {
            try await Task.sleep(for: .seconds(2))
            log(stats.poseReport())
            log("  " + room.report())
        }
        for s in sources { await s.stop() }
        client.setHeadTracking(false)
        client.quit()
        try await Task.sleep(for: .milliseconds(300))
    }
}
