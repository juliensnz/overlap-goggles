import CoreImage
import CoreVideo
import Foundation

/// When a content frame may go out while the pane moves. The bridge drops queued video on every acknowledged move
/// and waits for a keyframe, and the plane keeps showing the last picture meanwhile. So after a move the next frame
/// must be a keyframe, and while the head keeps moving those are limited to `motionKeysPerSecond`: moves stay fast,
/// content updates slow down. Holding still, frames go out at full rate as P-frames again.
public struct MotionKeyPolicy {
    public var minKeyInterval: Double
    public private(set) var needKey = true
    private var lastKeyAt = -Double.infinity

    public init(motionKeysPerSecond: Double) { minKeyInterval = 1 / max(motionKeysPerSecond, 0.1) }

    public mutating func moved() { needKey = true }
    public mutating func keyRequested() { needKey = true; lastKeyAt = -.infinity }

    /// Whether a new frame goes out now, and as a keyframe. When not, try again in `retryIn` seconds.
    public func decide(now: Double) -> (send: Bool, key: Bool, retryIn: Double) {
        if !needKey { return (true, false, 0) }
        let wait = lastKeyAt + minKeyInterval - now
        return wait <= 0 ? (true, true, 0) : (false, false, wait)
    }

    public mutating func sent(key: Bool, now: Double) {
        if key { needKey = false; lastKeyAt = now }
    }
}

/// A captured screen in an opaque GFX1 pane (format 2, no alpha conversion on the goggles) that follows the head.
/// Past the panel edge the picture slides inside the clamped pane (black around it), like the pinned card.
public final class DeskSender {
    public let client: BridgeClient
    public private(set) var pane: Pane
    public var log: ((String) -> Void)?
    public var onPose: ((Float, Float, Float, UInt64) -> Void)?
    private let work = DispatchQueue(label: "goggle-osd.desk")
    private var encoder: H264Encoder?
    private var policy: MotionKeyPolicy
    private var latest: CVPixelBuffer?
    private var dirty = false
    private var retryScheduled = false
    private var offset = (dx: 0, dy: 0)
    private var lastSentAt = 0.0
    private let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private var pool: CVPixelBufferPool?

    public private(set) var framesSent = 0, keysSent = 0, bytesSent = 0, framesShown = 0, moves = 0, captured = 0
    private var moveRTTs = [UInt64]()

    public init(client: BridgeClient, width: Int, height: Int, origin: (x: UInt32, y: UInt32), motionKeysPerSecond: Double) {
        self.client = client
        pane = Pane(x: origin.x, y: origin.y, width: UInt32(width), height: UInt32(height), format: .opaque)
        policy = MotionKeyPolicy(motionKeysPerSecond: motionKeysPerSecond)
    }

    public func start(bitRate: Int, guiOpacity: UInt32? = nil) async throws {
        client.onEvent = { [weak self] e in self?.work.async { self?.handle(e) } }
        client.onPaneMoved = { [weak self] p, rtt in self?.work.async { self?.moved(p, rttUs: rtt) } }
        try await client.configure(Configure(codec: .h264, pane: pane))
        if let guiOpacity, guiOpacity > 0 { try await client.setGuiAlpha(guiOpacity) }
        let (w, h) = (Int(pane.width), Int(pane.height))
        try work.sync {
            encoder = try H264Encoder(width: w, height: h, bitRate: bitRate)
            let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                          kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
                                          kCVPixelBufferIOSurfacePropertiesKey: [:]]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
    }

    /// A new captured picture (any thread). Only the newest one is kept.
    public func frame(_ buffer: CVPixelBuffer) {
        work.async {
            self.captured += 1
            self.latest = buffer
            self.dirty = true
            self.pump()
        }
    }

    public func move(x: UInt32, y: UInt32) { client.movePane(x: x, y: y) }

    public func setOffset(dx: Int, dy: Int) {
        work.async {
            guard (dx, dy) != self.offset else { return }
            self.offset = (dx, dy)
            self.dirty = true
            self.pump()
        }
    }

    public func takeMoveRTTs() -> [UInt64] { work.sync { defer { moveRTTs.removeAll() }; return moveRTTs } }
    public func flush() { work.sync {} }

    private func pump() {
        guard dirty, let latest, let encoder else { return }
        let now = Date.timeIntervalSinceReferenceDate
        let d = policy.decide(now: now)
        guard d.send else { retry(in: d.retryIn); return }
        do {
            let buffer = offset == (0, 0) ? latest : try shifted(latest)
            let au = try encoder.encode(buffer, forceKey: d.key)
            guard client.sendVideo(au) else { retry(in: 0.004); return }   // a move is in flight
            policy.sent(key: au.key, now: now)
            dirty = false
            lastSentAt = now
            framesSent += 1
            bytesSent += au.bytes.count
            if au.key { keysSent += 1 }
        } catch {
            log?("encode failed: \(error)")
            dirty = false
        }
    }

    private func retry(in seconds: Double) {
        guard !retryScheduled else { return }
        retryScheduled = true
        work.asyncAfter(deadline: .now() + max(seconds, 0.001)) {
            self.retryScheduled = false
            self.pump()
        }
    }

    private func shifted(_ buffer: CVPixelBuffer) throws -> CVPixelBuffer {
        guard let pool else { throw VideoError.noOutput }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { throw VideoError.noOutput }
        let w = CGFloat(pane.width), h = CGFloat(pane.height)
        // Core Image's origin is bottom-left: down on the panel is −y here.
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: .init(translationX: CGFloat(offset.dx), y: CGFloat(-offset.dy)))
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        ci.render(image.composited(over: black), to: out)
        return out
    }

    private func moved(_ p: Pane, rttUs: UInt64) {
        pane = p
        moves += 1
        moveRTTs.append(rttUs)
        policy.moved()
        // A frame sent while this move was on its way was dropped by the bridge: send the picture again.
        if Date.timeIntervalSinceReferenceDate - lastSentAt < Double(rttUs) / 1e6 + 0.005 { dirty = true }
        pump()
    }

    private func handle(_ event: BridgeMessage) {
        switch event {
        case .frame: framesShown += 1
        case .pose(let yaw, let pitch, let roll, let us): onPose?(yaw, pitch, roll, us)
        case .keyRequest:
            policy.keyRequested(); dirty = true; pump()
        case .log(let line):
            if line.hasPrefix("configure:") { break }
            log?("bridge: \(line)")
            if line.contains("keyframe") || line.contains("overflow") { policy.keyRequested(); dirty = true; pump() }
        default: break
        }
    }

    /// Content numbers since the last call: captured and sent frames per second, keyframes, bitrate.
    private var reportedAt = Date(), last = (captured: 0, sent: 0, keys: 0, bytes: 0)
    public func contentReport() -> String {
        work.sync {
            let dt = max(Date().timeIntervalSince(reportedAt), 0.001)
            let line = String(format: "content: captured %.0f/s, sent %.0f/s (%.0f keyframes/s), %.1f Mbit/s",
                              Double(captured - last.captured) / dt, Double(framesSent - last.sent) / dt,
                              Double(keysSent - last.keys) / dt, Double(bytesSent - last.bytes) * 8 / dt / 1e6)
            reportedAt = Date()
            last = (captured, framesSent, keysSent, bytesSent)
            return line
        }
    }
}
