import Foundation

/// `goggle-osd desk`: a Mac window (or the display) pinned in the room by head tracking: the virtual-desktop test.
public enum DeskTest {
    public struct Options {
        public var width = 1280, height = 720
        public var window: String?
        public var fps = 60
        public var seconds = 120.0
        public var leadMs = 30.0
        public var pixelsPerDegree = 49.5
        /// Head jitter while holding still would move the pane, and every move costs a keyframe: ignore smaller steps.
        public var deadbandPx = 2
        public var motionKeysPerSecond = 15.0
        public var bitRate = 8_000_000
        public var guiOpacity: UInt32?
        public init() {}
    }

    public static func run(host: String, port: UInt16, options o: Options, log: @escaping (String) -> Void = { print($0) }) async throws {
        let client = BridgeClient(host: host, port: port)
        let info = try await client.connect()
        log("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight) flags \(info.flags.rawValue)")
        let pinner = PanePinner(paneWidth: o.width, paneHeight: o.height, pixelsPerDegree: o.pixelsPerDegree)
        let sender = DeskSender(client: client, width: o.width, height: o.height,
                                origin: (UInt32(pinner.home.x), UInt32(pinner.home.y)), motionKeysPerSecond: o.motionKeysPerSecond)
        sender.log = log
        let stats = PinTest.Stats()
        var predictor = PosePredictor(leadMs: o.leadMs)
        var commanded = (x: pinner.home.x, y: pinner.home.y)
        sender.onPose = { yaw, pitch, _, deviceUs in
            let pose = predictor.update(yaw: yaw, pitch: pitch, deviceUs: deviceUs)
            let p = pinner.position(yaw: pose.yaw, pitch: pose.pitch)
            let ageUs = client.clockOffsetUs.map { Int64(bitPattern: BridgeClient.monotonicUs()) - (Int64(bitPattern: deviceUs) - $0) }
            stats.pose(yaw: pose.yaw, pitch: pose.pitch, edge: p.dx != 0 || p.dy != 0, ageUs: ageUs)
            // The wanted position, edge slide included, with a dead band against jitter.
            let want = (x: Int(p.x) + p.dx, y: Int(p.y) + p.dy)
            guard abs(want.x - commanded.x) >= o.deadbandPx || abs(want.y - commanded.y) >= o.deadbandPx else { return }
            commanded = want
            sender.move(x: p.x, y: p.y)
            sender.setOffset(dx: p.dx, dy: p.dy)
        }
        try await sender.start(bitRate: o.bitRate, guiOpacity: o.guiOpacity)

        let source = ScreenSource(width: o.width, height: o.height, fps: o.fps, window: o.window)
        try await source.start { sender.frame($0) }
        log("capturing the \(source.what) at \(o.width)x\(o.height), up to \(o.fps) fps, \(o.bitRate / 1_000_000) Mbit/s")
        client.setHeadTracking(true)
        log("head tracking on (OK recentres), prediction \(Int(o.leadMs)) ms, dead band \(o.deadbandPx) px, "
            + "keyframes while moving ≤ \(Int(o.motionKeysPerSecond))/s")

        let start = Date()
        while Date().timeIntervalSince(start) < o.seconds {
            try await Task.sleep(for: .seconds(2))
            log(stats.report(rtts: sender.takeMoveRTTs(), shown: sender.framesShown, pane: sender.pane))
            log("  " + sender.contentReport())
        }
        await source.stop()
        client.setHeadTracking(false)
        sender.flush()
        log("done: \(sender.moves) moves, \(sender.framesSent) frames sent (\(sender.keysSent) keyframes), \(sender.framesShown) shown")
        client.quit()
        try await Task.sleep(for: .milliseconds(300))
    }
}
