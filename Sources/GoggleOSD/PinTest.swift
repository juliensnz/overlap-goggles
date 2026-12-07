import Foundation

/// Head pose → pane position, so the pane seems to stay put in the room while the head turns (the virtual-desktop
/// trick, on the lap card). Turning right (+yaw) moves the pane left; looking up (+pitch) moves it down.
public struct PanePinner {
    /// The goggles show about 38.8° across 1920 px (44° diagonal), so ≈ 49.5 px per degree.
    public var pixelsPerDegree: Double = 49.5
    public var paneWidth: Int
    public var paneHeight: Int
    public var panelWidth = BridgeProtocol.panelWidth
    public var panelHeight = BridgeProtocol.panelHeight

    public init(paneWidth: Int, paneHeight: Int, pixelsPerDegree: Double = 49.5) {
        (self.paneWidth, self.paneHeight, self.pixelsPerDegree) = (paneWidth, paneHeight, pixelsPerDegree)
    }

    /// Where the pane sits when looking straight ahead: the panel centre.
    public var home: (x: Int, y: Int) { ((panelWidth - paneWidth) / 2, (panelHeight - paneHeight) / 2) }

    /// The pane's top-left for a pose. A pane can't leave the panel, so past an edge it stays at the edge and the card
    /// slides inside it instead: `dx`, `dy` is how far (0, 0 while the whole card is on the panel).
    public func position(yaw: Double, pitch: Double) -> (x: UInt32, y: UInt32, dx: Int, dy: Int) {
        var yaw = yaw.truncatingRemainder(dividingBy: 360)
        if yaw > 180 { yaw -= 360 } else if yaw < -180 { yaw += 360 }
        let x = Int((Double(home.x) - yaw * pixelsPerDegree).rounded())
        let y = Int((Double(home.y) + pitch * pixelsPerDegree).rounded())
        let cx = min(max(x, 0), panelWidth - paneWidth), cy = min(max(y, 0), panelHeight - paneHeight)
        return (UInt32(cx), UInt32(cy), x - cx, y - cy)
    }
}

/// Raw goggles pose → the pose to draw for. Pitch is absolute (gravity), so it is zeroed at the start and at every
/// recentre (OK on the goggles resets yaw only; seen as a yaw jump no head can make). Then the pose is extrapolated
/// `leadMs` ahead from the head's angular velocity, to make up for the time until the moved pane is on screen.
public struct PosePredictor {
    public var leadMs: Double
    private var last: (yaw: Double, pitch: Double, us: UInt64)?
    private var pitchZero: Double?
    private var vYaw = 0.0, vPitch = 0.0   // degrees per second, smoothed

    public init(leadMs: Double) { self.leadMs = leadMs }

    public mutating func update(yaw: Float, pitch: Float, deviceUs: UInt64) -> (yaw: Double, pitch: Double) {
        let (yaw, pitch) = (Double(yaw), Double(pitch))
        if let l = last {
            var dYaw = yaw - l.yaw
            if dYaw > 180 { dYaw -= 360 } else if dYaw < -180 { dYaw += 360 }
            let dt = Double(deviceUs &- l.us) / 1e6
            if abs(dYaw) > 15 {                          // a recentre, not a head turn
                pitchZero = pitch
                (vYaw, vPitch) = (0, 0)
            } else if dt > 0, dt < 0.1 {
                vYaw = 0.6 * vYaw + 0.4 * dYaw / dt
                vPitch = 0.6 * vPitch + 0.4 * (pitch - l.pitch) / dt
            }
        }
        if pitchZero == nil { pitchZero = pitch }
        last = (yaw, pitch, deviceUs)
        let lead = leadMs / 1000
        return (yaw + vYaw * lead, pitch - pitchZero! + vPitch * lead)
    }
}

/// `goggle-osd pin`: the lap card pinned in the room by head tracking, with numbers on how well moves keep up.
public enum PinTest {
    public static func run(host: String, port: UInt16, seconds: Double, pixelsPerDegree: Double, leadMs: Double,
                           guiOpacity: UInt32? = nil, log: @escaping (String) -> Void = { print($0) }) async throws {
        let client = BridgeClient(host: host, port: port)
        let info = try await client.connect()
        log("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight) flags \(info.flags.rawValue)")
        let renderer = LapOSDRenderer()
        let pinner = PanePinner(paneWidth: renderer.width, paneHeight: renderer.height, pixelsPerDegree: pixelsPerDegree)
        let home = pinner.home
        let sender = OSDSender(client: client, renderer: renderer, origin: (UInt32(home.x), UInt32(home.y)))
        sender.log = log
        let stats = Stats()
        var predictor = PosePredictor(leadMs: leadMs)
        let card = LapOSDState(phase: .ready)   // a still card: moves then need no video at all
        sender.onPose = { yaw, pitch, _, deviceUs in
            let pose = predictor.update(yaw: yaw, pitch: pitch, deviceUs: deviceUs)
            let p = pinner.position(yaw: pose.yaw, pitch: pose.pitch)
            let ageUs = client.clockOffsetUs.map { Int64(bitPattern: BridgeClient.monotonicUs()) - (Int64(bitPattern: deviceUs) - $0) }
            stats.pose(yaw: pose.yaw, pitch: pose.pitch, edge: p.dx != 0 || p.dy != 0, ageUs: ageUs)
            sender.move(x: p.x, y: p.y)
            sender.show(card, offset: (p.dx, p.dy))
        }
        try await sender.start(guiOpacity: guiOpacity)
        client.setHeadTracking(true)
        log("pane \(sender.pane.width)x\(sender.pane.height) at the panel centre; head tracking on (OK recentres), "
            + "prediction \(Int(leadMs)) ms")
        log("turn your head slowly, then quickly: the card should stay where it was in the room")

        sender.show(card)
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            try await Task.sleep(for: .seconds(2))
            log(stats.report(rtts: sender.takeMoveRTTs(), shown: sender.framesShown, pane: sender.pane))
        }
        client.setHeadTracking(false)
        sender.flush()
        log("done: \(sender.moves) moves, \(sender.framesSent) frames sent, \(sender.framesShown) shown")
        client.quit()
        try await Task.sleep(for: .milliseconds(300))
    }

    final class Stats: @unchecked Sendable {
        private let lock = NSLock()
        private var poses = 0, edge = 0
        private var ages = [Int64]()
        private var yaw = 0.0, pitch = 0.0
        private var since = Date()

        func pose(yaw: Double, pitch: Double, edge e: Bool, ageUs: Int64?) {
            lock.withLock {
                poses += 1
                if e { edge += 1 }
                if let ageUs { ages.append(ageUs) }
                (self.yaw, self.pitch) = (yaw, pitch)
            }
        }

        /// Head numbers only (the room test has no pane moves).
        func poseReport() -> String {
            lock.withLock {
                let dt = max(Date().timeIntervalSince(since), 0.001)
                let a = ages.sorted()
                let age = a.isEmpty ? "-" : String(format: "%.1f", Double(a[a.count / 2]) / 1000)
                let line = "poses \(Int(Double(poses) / dt))/s (age p50 \(age) ms), "
                    + String(format: "yaw %+.1f° pitch %+.1f°", yaw, pitch)
                (poses, edge, since) = (0, 0, Date())
                ages.removeAll()
                return line
            }
        }

        func report(rtts: [UInt64], shown: Int, pane: Pane) -> String {
            lock.withLock {
                let dt = max(Date().timeIntervalSince(since), 0.001)
                func ms<T: BinaryInteger>(_ values: [T], _ q: Double) -> String {
                    let v = values.sorted()
                    return v.isEmpty ? "-" : String(format: "%.1f", Double(v[min(Int(Double(v.count) * q), v.count - 1)]) / 1000)
                }
                let line = "poses \(Int(Double(poses) / dt))/s (age p50 \(ms(ages, 0.5)) ms), moves \(Int(Double(rtts.count) / dt))/s "
                    + "(round trip p50 \(ms(rtts, 0.5)) p95 \(ms(rtts, 0.95)) ms), "
                    + String(format: "yaw %+.1f° pitch %+.1f°", yaw, pitch)
                    + ", pane +\(pane.x)+\(pane.y)\(edge > 0 ? ", past the edge" : ""), \(shown) shown"
                (poses, edge, since) = (0, 0, Date())
                ages.removeAll()
                return line
            }
        }
    }
}
