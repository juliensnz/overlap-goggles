import Foundation
import Testing
@testable import GoggleOSD

@Suite struct PinnerTests {
    let pinner = PanePinner(paneWidth: 560, paneHeight: 128)

    @Test func straightAheadIsTheCentre() {
        let p = pinner.position(yaw: 0, pitch: 0)
        #expect((p.x, p.y, p.dx, p.dy) == (680, 476, 0, 0))
    }

    @Test func thePaneMovesAgainstTheHead() {
        let right = pinner.position(yaw: 5, pitch: 0)      // head right → pane left
        #expect(right.x == 433 && right.y == 476)         // 680 − 5° × 49.5 px, rounded
        let up = pinner.position(yaw: 0, pitch: 4)         // head up → pane down
        #expect(up.x == 680 && up.y == 476 + 198)
    }

    @Test func pastTheEdgeTheCardSlidesInsideThePane() {
        let far = pinner.position(yaw: -20, pitch: -10)    // wants x 1670, y −19
        #expect((far.x, far.y, far.dx, far.dy) == (1360, 0, 310, -19))
        let wrapped = pinner.position(yaw: 355, pitch: 0)  // −5°
        #expect(wrapped.x == 928 && wrapped.dx == 0)         // 680 + 247.5, rounded
    }

    @Test func shiftingLeavesTransparencyBehind() {
        var img = BGRAImage(width: 4, height: 2)
        for i in stride(from: 3, to: img.pixels.count, by: 4) { img.pixels[i] = 255 }
        let s = img.shifted(dx: 3, dy: -1)
        #expect(s.alpha(3, 0) == 255 && s.alpha(2, 0) == 0 && s.alpha(3, 1) == 0)
        #expect(img.shifted(dx: 9, dy: 0).pixels.allSatisfy { $0 == 0 })
    }
}

@Suite struct PredictorTests {
    @Test func pitchStartsAtZeroAndRecentresWithYaw() {
        var p = PosePredictor(leadMs: 0)
        #expect(p.update(yaw: 0, pitch: -15.6, deviceUs: 0).pitch == 0)   // head tilted down at the start
        #expect(abs(p.update(yaw: 0, pitch: -14.6, deviceUs: 10_000).pitch - 1) < 1e-4)
        _ = p.update(yaw: 30, pitch: -14.6, deviceUs: 20_000)              // still turned
        let recentred = p.update(yaw: 0, pitch: -10, deviceUs: 30_000)     // OK: yaw jumps back to 0
        #expect(recentred.yaw == 0 && recentred.pitch == 0)
    }

    @Test func itLeadsAConstantTurn() {
        var p = PosePredictor(leadMs: 50)
        var out = (yaw: 0.0, pitch: 0.0)
        for i in 0...30 { out = p.update(yaw: Float(i) * 0.5, pitch: 0, deviceUs: UInt64(i) * 10_000) }   // 50°/s
        #expect(abs(out.yaw - (15 + 2.5)) < 0.1)                           // 50 ms ahead at 50°/s
    }
}

@Suite(.serialized) struct PinSessionTests {
    @Test func headPosesMoveThePaneWithoutVideo() async throws {
        let port = UInt16.random(in: 48001...52000)
        let bridge = try FakeBridge(port: port)
        bridge.poseAt = { t in (Float(10 * t), 0) }   // turning right at 10°/s
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(100))

        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        let renderer = LapOSDRenderer()
        let pinner = PanePinner(paneWidth: renderer.width, paneHeight: renderer.height)
        let sender = OSDSender(client: client, renderer: renderer, origin: (UInt32(pinner.home.x), UInt32(pinner.home.y)))
        sender.onPose = { yaw, pitch, _, _ in
            let p = pinner.position(yaw: Double(yaw), pitch: Double(pitch))
            sender.move(x: p.x, y: p.y)
        }
        try await sender.start()
        sender.show(LapOSDState(phase: .ready))
        client.setHeadTracking(true)
        try await Task.sleep(for: .milliseconds(800))
        client.setHeadTracking(false)
        // Let the last acknowledgements and keyframes land (the fake decodes on the queue that answers).
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            try await Task.sleep(for: .milliseconds(100))
            sender.flush()
            if bridge.pane?.x == sender.pane.x && sender.pane.x < 680 - 200 { break }
        }

        #expect(sender.moves > 10)
        #expect(sender.pane.x < 680 - 200)                     // about 8° to the right by now → ≥ 200 px left
        #expect(bridge.pane == sender.pane)                   // the plane is where the sender thinks
        #expect(sender.framesSent == 1)                       // a still card: moving it needs no video
        client.quit()
    }
}

@Suite struct PinLaunchTests {
    @Test func headTrackingDropsTheNoTrackingFlag() {
        let launcher = BridgeLauncher(adb: ADB(path: "adb", runner: ProcessRunner()), runner: ProcessRunner())
        #expect(launcher.requestLine == "pcdisplay -1 -H -p 42420")
        launcher.headTracking = true
        #expect(launcher.requestLine == "pcdisplay -1 -p 42420")
    }
}
