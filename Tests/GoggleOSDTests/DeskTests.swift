import CoreVideo
import Foundation
import Testing
@testable import GoggleOSD

@Suite struct MotionKeyPolicyTests {
    @Test func keyAfterAMoveThenRateLimitedWhileMoving() {
        var p = MotionKeyPolicy(motionKeysPerSecond: 10)
        #expect(p.decide(now: 0) == (true, true, 0))          // the first frame is a keyframe
        p.sent(key: true, now: 0)
        #expect(p.decide(now: 0.01) == (true, false, 0))      // still: P-frames
        p.moved()
        let soon = p.decide(now: 0.05)                         // moved, but a keyframe went out 50 ms ago
        #expect(!soon.send && abs(soon.retryIn - 0.05) < 1e-9)
        #expect(p.decide(now: 0.1) == (true, true, 0))
        p.sent(key: true, now: 0.1)
        p.keyRequested()                                       // the bridge asks: no waiting
        #expect(p.decide(now: 0.11) == (true, true, 0))
    }
}

@Suite(.serialized) struct DeskSessionTests {
    /// A flat picture, with a small square at `mark` (a cursor-sized change, like most desktop updates).
    private func buffer(_ shade: UInt8, _ w: Int, _ h: Int, mark: Int? = nil) throws -> CVPixelBuffer {
        var img = BGRAImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let o = img.offset(x, y)
                let on = mark.map { x >= $0 && x < $0 + 16 && y >= 80 && y < 96 } ?? false
                let v: UInt8 = on ? 250 : shade
                (img.pixels[o], img.pixels[o + 1], img.pixels[o + 2], img.pixels[o + 3]) = (v, v, v, 255)
            }
        }
        return try H264Encoder.pixelBuffer(img)
    }

    @Test func changingContentWhileMovingKeepsKeyframesLimited() async throws {
        let port = UInt16.random(in: 52001...56000)
        let bridge = try FakeBridge(port: port)
        bridge.poseAt = { t in (Float(10 * t), 0) }           // turning right at 10°/s
        let lock = NSLock()
        var last: (BGRAImage, Pane?)?
        bridge.onShown = { img, pane in lock.withLock { last = (img, pane) } }
        try bridge.start()
        defer { bridge.stop() }

        let (w, h) = (320, 180)
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        let pinner = PanePinner(paneWidth: w, paneHeight: h)
        let sender = DeskSender(client: client, width: w, height: h, origin: (UInt32(pinner.home.x), UInt32(pinner.home.y)),
                                motionKeysPerSecond: 10)
        sender.onPose = { yaw, pitch, _, _ in
            let p = pinner.position(yaw: Double(yaw), pitch: Double(pitch))
            sender.move(x: p.x, y: p.y)
            sender.setOffset(dx: p.dx, dy: p.dy)
        }
        try await sender.start(bitRate: 2_000_000)
        client.setHeadTracking(true)
        // A picture that changes 50 times a second while the head turns.
        let began = Date()
        for i in 0..<50 {
            sender.frame(try buffer(90, w, h, mark: i * 5))
            try await Task.sleep(for: .milliseconds(20))
        }
        let elapsed = Date().timeIntervalSince(began)
        client.setHeadTracking(false)
        try await Task.sleep(for: .milliseconds(300))
        sender.flush()

        #expect(sender.moves > 20)
        let allowed = Int((elapsed + 0.3) * 10) + 2
        #expect(sender.keysSent <= allowed, "\(sender.keysSent) keyframes in \(elapsed + 0.3) s at ≤ 10/s")
        #expect(sender.framesShown > 0)
        let (img, pane) = try #require(lock.withLock { last })
        #expect(pane?.format == .opaque && pane == bridge.pane)
        #expect(img.width == w && img.height == h)
        client.quit()
    }

    @Test func pastTheEdgeThePictureSlidesOverBlack() async throws {
        let port = UInt16.random(in: 56001...60000)
        let bridge = try FakeBridge(port: port)
        let lock = NSLock()
        var last: BGRAImage?
        bridge.onShown = { img, _ in lock.withLock { last = img } }
        try bridge.start()
        defer { bridge.stop() }
        let (w, h) = (320, 180)
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        let sender = DeskSender(client: client, width: w, height: h, origin: (0, 0), motionKeysPerSecond: 10)
        try await sender.start(bitRate: 2_000_000)
        sender.setOffset(dx: 160, dy: 0)                       // half the picture off to the right
        sender.frame(try buffer(230, w, h))
        try await Task.sleep(for: .milliseconds(400))
        sender.flush()
        let img = try #require(lock.withLock { last })
        func luma(_ x: Int, _ y: Int) -> Int { Int(img.pixels[img.offset(x, y) + 1]) }
        #expect(luma(40, 90) < 30)                             // left half: black
        #expect(luma(280, 90) > 180)                           // right half: the picture
        client.quit()
    }
}
