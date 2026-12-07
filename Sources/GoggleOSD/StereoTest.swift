import CoreGraphics
import CoreImage
import CoreText
import CoreVideo
import Foundation

/// Side-by-side stereo test frames for the bridge's stereo layout (2560×720: the left eye's 1280×720, then the right
/// eye's; the bridge crops each half onto its own VOP and switches VOP0 to DJI's 3D timing). Per eye: a coloured
/// letter only that eye sees (which eye is which), a border on the half's edge (cropped or scaled?), a grid on the
/// screen plane, bars at fixed disparities, and the lap card swinging in depth.
///
/// Disparity `d` in pixels of one eye: positive is nearer than the screen plane (crossed: the left eye's copy moves
/// right, the right eye's left), negative farther.
public final class StereoPattern {
    public static let width = 2560, height = 720
    public static let eyeWidth = width / 2
    /// The card's swing: ±this many pixels, one period every `period` seconds.
    public var swing = 20.0, period = 4.0
    /// Topology probe instead of the depth scene: four labelled 640-px columns A | B | C | D across the stream, with a
    /// pixel ruler, to see which part of the frame each eye gets in the goggles' 3D mode.
    public var probe = false
    private var pool: CVPixelBufferPool?
    private let card = LapOSDRenderer()
    private var cardImage: (second: Int, image: CGImage)?

    public init() {
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                      kCVPixelBufferWidthKey: Self.width, kCVPixelBufferHeightKey: Self.height,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:]]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    }

    /// The card's disparity at time `t` (s).
    public func cardDisparity(at t: Double) -> Double { swing * sin(2 * .pi * t / period) }

    public func render(at t: Double) throws -> CVPixelBuffer {
        guard let pool else { throw VideoError.noOutput }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { throw VideoError.noOutput }
        CVPixelBufferLockBaseAddress(out, [])
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(out), width: Self.width, height: Self.height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(out),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: BGRAImage.bitmapInfo.rawValue)
        else { throw VideoError.noOutput }
        if probe { drawProbe(in: ctx); return out }
        let cardCG = try cardImage(at: t)
        for eye in 0..<2 {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(eye * Self.eyeWidth), y: 0)
            ctx.clip(to: CGRect(x: 0, y: 0, width: Self.eyeWidth, height: Self.height))
            draw(eye: eye, t: t, card: cardCG, in: ctx)
            ctx.restoreGState()
        }
        return out
    }

    /// x of an object centred at `x` with disparity `d`, as `eye` (0 left, 1 right) sees it.
    static func shift(_ x: CGFloat, _ d: Double, eye: Int) -> CGFloat { x + CGFloat(eye == 0 ? d / 2 : -d / 2) }

    private func draw(eye: Int, t: Double, card: CGImage, in ctx: CGContext) {
        let w = CGFloat(Self.eyeWidth), h = CGFloat(Self.height)
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.06, blue: 0.09, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // Screen-plane grid (disparity 0), 80 px cells.
        ctx.setStrokeColor(CGColor(gray: 0.22, alpha: 1))
        ctx.setLineWidth(1)
        for x in stride(from: CGFloat(0), through: w, by: 80) { ctx.move(to: CGPoint(x: x + 0.5, y: 0)); ctx.addLine(to: CGPoint(x: x + 0.5, y: h)) }
        for y in stride(from: CGFloat(0), through: h, by: 80) { ctx.move(to: CGPoint(x: 0, y: y + 0.5)); ctx.addLine(to: CGPoint(x: w, y: y + 0.5)) }
        ctx.strokePath()
        // Edge of the half: shows whether each eye gets all of it, 1:1 or scaled.
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.8, blue: 0.1, alpha: 1))
        ctx.setLineWidth(6)
        ctx.stroke(CGRect(x: 3, y: 3, width: w - 6, height: h - 6))
        // Only this eye's letter: close one eye to check the mapping.
        let eyeColor = eye == 0 ? CGColor(srgbRed: 1, green: 0.3, blue: 0.3, alpha: 1) : CGColor(srgbRed: 0.3, green: 0.85, blue: 1, alpha: 1)
        text(eye == 0 ? "L" : "R", size: 72, color: eyeColor, at: CGPoint(x: eye == 0 ? 40 : w - 100, y: h - 110), in: ctx)

        // Fixed bars, far (left) to near (right), lower third.
        let bars: [Double] = [-16, -8, 0, 8, 16]
        for (i, d) in bars.enumerated() {
            let cx = w * CGFloat(i + 1) / CGFloat(bars.count + 1)
            let x = Self.shift(cx, d, eye: eye)
            ctx.setFillColor(CGColor(srgbRed: 0.25 + 0.15 * CGFloat(i), green: 0.55, blue: 0.95 - 0.15 * CGFloat(i), alpha: 1))
            ctx.fill(CGRect(x: x - 70, y: 90, width: 140, height: 120))
            let label = d == 0 ? "screen" : (d < 0 ? "far \(Int(-d))" : "near \(Int(d))")
            text(label, size: 26, color: CGColor(gray: 1, alpha: 1), at: CGPoint(x: x - 60, y: 60), in: ctx)
        }

        // The lap card, swinging in depth.
        let d = cardDisparity(at: t)
        let cw = CGFloat(card.width), ch = CGFloat(card.height)
        let x = Self.shift(w / 2, d, eye: eye) - cw / 2
        ctx.draw(card, in: CGRect(x: x, y: 380, width: cw, height: ch))
        text(String(format: "%+.0f px", d), size: 24, color: CGColor(gray: 0.85, alpha: 1),
             at: CGPoint(x: x + cw / 2 - 40, y: 345), in: ctx)
    }

    private func drawProbe(in ctx: CGContext) {
        let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.85, 0.2, 0.2), (0.2, 0.7, 0.3), (0.2, 0.4, 0.9), (0.9, 0.75, 0.1)]
        let h = CGFloat(Self.height)
        for (i, c) in colors.enumerated() {
            let x = CGFloat(i * 640)
            ctx.setFillColor(CGColor(srgbRed: c.0 * 0.45, green: c.1 * 0.45, blue: c.2 * 0.45, alpha: 1))
            ctx.fill(CGRect(x: x, y: 0, width: 640, height: h))
            text(["A", "B", "C", "D"][i], size: 260, color: CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1),
                 at: CGPoint(x: x + 230, y: 260), in: ctx)
            // Ruler: a tick every 40 px, labelled every 160, so a cut or a scale shows in numbers.
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            for tx in stride(from: 0, to: 640, by: 40) {
                let big = tx % 160 == 0
                ctx.fill(CGRect(x: x + CGFloat(tx), y: h - (big ? 60 : 30), width: 2, height: big ? 60 : 30))
                if big { text("\(i * 640 + tx)", size: 22, color: CGColor(gray: 1, alpha: 1), at: CGPoint(x: x + CGFloat(tx) + 6, y: h - 90), in: ctx) }
            }
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(4)
            ctx.stroke(CGRect(x: x + 2, y: 2, width: 636, height: h - 4))
        }
    }

    private func cardImage(at t: Double) throws -> CGImage {
        let second = Int(t * 10)   // the running clock to the tenth
        if let c = cardImage, c.second == second { return c.image }
        let state = LapOSDState(phase: .racing(currentLap: t.truncatingRemainder(dividingBy: 20)), lapsDone: 2, lapsTotal: 5,
                                lastLap: 19.42, bestLap: 19.18, lastDelta: 0.24)
        guard let image = card.render(state).cgImage() else { throw VideoError.noOutput }
        cardImage = (second, image)
        return image
    }

    private func text(_ s: String, size: CGFloat, color: CGColor, at p: CGPoint, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): LapOSDRenderer.font(size: size, bold: true),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        ctx.textPosition = p
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs)), ctx)
    }
}

/// Moves the two halves of a side-by-side frame towards each other by `pixels` each (negative: apart). Unreal's
/// emulated headset shifts each eye's projection for lenses that re-centre it; the goggles don't, so the views land too
/// far apart. Black fills what moves in from the edges.
public final class StereoConverge {
    public var pixels = 0
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?

    public init() {
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                      kCVPixelBufferWidthKey: StereoPattern.width, kCVPixelBufferHeightKey: StereoPattern.height,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:]]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    }

    public func apply(_ frame: CVPixelBuffer) -> CVPixelBuffer {
        guard pixels != 0, let pool else { return frame }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return frame }
        let src = CIImage(cvPixelBuffer: frame)
        let w = CGFloat(StereoPattern.eyeWidth), h = CGFloat(StereoPattern.height), s = CGFloat(pixels)
        let left = CGRect(x: 0, y: 0, width: w, height: h), right = CGRect(x: w, y: 0, width: w, height: h)
        let l = src.cropped(to: left).transformed(by: .init(translationX: s, y: 0)).cropped(to: left)
        let r = src.cropped(to: right).transformed(by: .init(translationX: -s, y: 0)).cropped(to: right)
        let image = l.composited(over: r).composited(over: CIImage(color: .black).cropped(to: left.union(right)))
        ci.render(image, to: out)
        return out
    }
}

/// `goggle-osd stereo`: the stereo pattern as full-panel video in the bridge's side-by-side layout.
public enum StereoTest {
    public struct Options {
        public var seconds = 60.0
        public var fps = 30
        public var bitRate = 10_000_000
        public var swing = 20.0
        /// A window already side by side (a sim started with stereo emulation) instead of the pattern: captured at
        /// 2560×720, left half to the left eye.
        public var window: String?
        /// Window mode: each half moved this many pixels towards the other (changed live from stdin).
        public var converge = 0
        /// The A|B|C|D column probe instead of the depth scene.
        public var probe = false
        public init() {}
    }

    public enum Failure: Error, CustomStringConvertible {
        case noStereo(UInt32)
        public var description: String {
            switch self {
            case .noStereo(let flags):
                return "the bridge offers no stereo (flags \(flags)): it needs direct VOP output and no mono decoder open yet "
                    + "(a menu-started bridge has one for its waiting screen; start it for a PC session, -1)"
            }
        }
    }

    public static func run(client: BridgeClient, options o: Options, log: @escaping (String) -> Void = { print($0) }) async throws {
        // The window first: a missing one or no capture permission stops here, before the bridge is used.
        var source: ScreenSource?
        if let q = o.window {
            let (window, name) = try await ScreenSource.findWindow(q)
            source = ScreenSource(width: StereoPattern.width, height: StereoPattern.height, fps: o.fps, window: window, name: name)
            source?.screenRegion = true   // game windows: their Metal layer captures empty
        }
        let info = try await client.connect()
        log("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight) flags \(info.flags.rawValue)")
        guard info.flags.contains(.stereo) else { throw Failure.noStereo(info.flags.rawValue) }
        try await client.configure(Configure(codec: .h264, stereo: true, pane: nil))
        log("stereo acknowledged: \(StereoPattern.width)x\(StereoPattern.height) side by side, \(o.fps) fps, "
            + "\(o.bitRate / 1_000_000) Mbit/s; card swings ±\(Int(o.swing)) px every 4 s")

        let pattern = StereoPattern()
        pattern.swing = o.swing
        pattern.probe = o.probe
        let encoder = try LiveH264Encoder(width: StereoPattern.width, height: StereoPattern.height, bitRate: o.bitRate, fps: o.fps)
        let lock = NSLock()
        var needKey = true, sent = 0, shown = 0, bytes = 0, lastKeyAt = 0.0
        encoder.onOutput = { au, pts, _ in
            _ = client.sendVideo(au, ptsUs: pts)
            lock.withLock { sent += 1; bytes += au.bytes.count }
        }
        encoder.onError = { log("encode: \($0)") }
        client.onEvent = { e in
            switch e {
            case .frame: lock.withLock { shown += 1 }
            case .keyRequest: lock.withLock { needKey = true }
            case .log(let line):
                log("bridge: \(line)")
                if line.contains("keyframe") || line.contains("overflow") { lock.withLock { needKey = true } }
            default: break
            }
        }

        // Window mode: the newest captured frame, encoded once (the last one again when the bridge wants a keyframe).
        var latest: CVPixelBuffer?, last: CVPixelBuffer?
        let converge = StereoConverge()
        converge.pixels = o.converge
        if let source {
            source.onRegion = { r in log("source: region now \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)) pt") }
            try await source.start { buffer in lock.withLock { latest = buffer } }
            log("source: \(source.what) (left half → left eye)")
            log("convergence \(o.converge) px: type a number of pixels and Enter to change it live (larger brings the views together)")
            Thread.detachNewThread {
                while let line = readLine() {
                    guard let v = Int(line.trimmingCharacters(in: .whitespaces)) else { continue }
                    lock.withLock { converge.pixels = v; needKey = true }
                    log("convergence \(v) px")
                }
            }
        }
        let start = Date.timeIntervalSinceReferenceDate
        var lastReport = start
        let frame = 1 / Double(o.fps)
        var next = start
        while Date.timeIntervalSinceReferenceDate - start < o.seconds {
            // One frame in the encoder at most, so nothing queues behind it.
            while encoder.inFlight > 0 { try await Task.sleep(for: .milliseconds(1)) }
            let now = Date.timeIntervalSinceReferenceDate
            // One keyframe per 300 ms at most: a decoder in trouble asks on every frame.
            let key = lock.withLock { () -> Bool in
                guard needKey, now - lastKeyAt >= 0.3 else { return false }
                (needKey, lastKeyAt) = (false, now)
                return true
            }
            if source == nil {
                encoder.encode(try pattern.render(at: now - start), ptsUs: BridgeClient.monotonicUs(), forceKey: key)
            } else if let frame = lock.withLock({ () -> CVPixelBuffer? in defer { latest = nil }; return latest }) ?? (key ? last : nil) {
                let frame = lock.withLock { () -> Int in converge.pixels } == 0 ? frame : converge.apply(frame)
                last = frame
                encoder.encode(frame, ptsUs: BridgeClient.monotonicUs(), forceKey: key)
            } else if key {
                lock.withLock { needKey = true }   // nothing captured yet: keep the request for the first frame
            }
            if now - lastReport >= 2 {
                let (s, sh, b) = lock.withLock { () -> (Int, Int, Int) in
                    defer { (sent, shown, bytes) = (0, 0, 0) }
                    return (sent, shown, bytes)
                }
                let dt = now - lastReport
                log(String(format: "sent %.0f/s, shown %.0f/s, %.1f Mbit/s", Double(s) / dt, Double(sh) / dt, Double(b) * 8 / dt / 1e6))
                lastReport = now
            }
            next += frame
            let wait = next - Date.timeIntervalSinceReferenceDate
            if wait > 0 { try await Task.sleep(for: .seconds(wait)) } else { next = Date.timeIntervalSinceReferenceDate }
        }
        await source?.stop()
        client.quit()
        try await Task.sleep(for: .milliseconds(300))
    }
}
