import CoreVideo
import Foundation
import Testing
@testable import GoggleOSD

@Suite struct RoomLayoutTests {
    @Test func windowsSitSideBySideAroundTheMiddle() {
        let layout = RoomLayout(sizes: [(990, 540), (990, 540), (990, 540)], gapDegrees: 4)   // 20° wide each
        #expect(layout.slots.map(\.yaw) == [-24, 0, 24])
        let ahead = layout.origin(of: layout.slots[1], yaw: 0, pitch: 0)
        #expect(ahead.x == 960 - 495 && ahead.y == 540 - 270)
        let lookRight = layout.origin(of: layout.slots[2], yaw: 24, pitch: 0)   // turn to the right one: centred
        #expect(lookRight.x == 960 - 495)
        let lookUp = layout.origin(of: layout.slots[1], yaw: 0, pitch: 2)       // up 2° → the room 99 px lower
        #expect(lookUp.y == 540 - 270 + 99)
    }

    @Test func oneWindowIsStraightAhead() {
        #expect(RoomLayout(sizes: [(1280, 720)]).slots.map(\.yaw) == [0])
    }
}

@Suite struct RoomRendererTests {
    private func flat(_ v: UInt8, _ w: Int, _ h: Int) throws -> CVPixelBuffer {
        var img = BGRAImage(width: w, height: h)
        for i in stride(from: 0, to: img.pixels.count, by: 4) { (img.pixels[i], img.pixels[i + 1], img.pixels[i + 2], img.pixels[i + 3]) = (v, v, v, 255) }
        return try H264Encoder.pixelBuffer(img)
    }

    private func green(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> UInt8 {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        return p[y * CVPixelBufferGetBytesPerRow(b) + x * 4 + 1]
    }

    @Test func twoWindowsHalfInViewBothShow() throws {
        let layout = RoomLayout(sizes: [(400, 300), (400, 300)], gapDegrees: 2)   // ≈ ±5°
        let out = try RoomRenderer(width: 960, height: 540)
            .render(layout, pictures: [try flat(200, 400, 300), try flat(100, 400, 300)], yaw: 0, pitch: 0)
        // Looking at the gap: the left window on the left half, the right one on the right half, black between.
        #expect(green(out, 300, 270) > 180)
        #expect(green(out, 660, 270) > 80 && green(out, 660, 270) < 120)
        #expect(green(out, 480, 270) < 10)
        #expect(green(out, 300, 30) < 10)                                     // above the windows
    }

    @Test func aWindowWithoutAFrameIsAGreyPlaceholder() throws {
        let layout = RoomLayout(sizes: [(400, 300)])
        let out = try RoomRenderer(width: 960, height: 540).render(layout, pictures: [nil], yaw: 0, pitch: 0)
        #expect(green(out, 480, 270) > 20 && green(out, 480, 270) < 50)
    }
}

@Suite(.serialized) struct RoomSessionTests {
    @Test func everyHeadPoseRedrawsTheViewAsFullScreenVideo() async throws {
        let port = UInt16.random(in: 60001...63000)
        let bridge = try FakeBridge(port: port)
        bridge.poseAt = { t in (Float(10 * t), 0) }
        try bridge.start()
        defer { bridge.stop() }
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        let layout = RoomLayout(sizes: [(640, 360), (640, 360)])
        let room = RoomStreamer(client: client, layout: layout)
        room.onPose = { yaw, pitch, _, _ in room.look(yaw: Double(yaw), pitch: Double(pitch)) }
        try await room.start(bitRate: 8_000_000)
        client.setHeadTracking(true)
        try await Task.sleep(for: .milliseconds(1500))
        client.setHeadTracking(false)
        let report = room.report()
        #expect(bridge.pane == nil)                                           // full panel, no pane
        let drawn = Int(report.split(separator: " ")[2].split(separator: "/")[0]) ?? 0   // "view: drawn N/s, …"
        #expect(drawn >= 10, "\(report)")
        #expect(report.contains("drawn→shown p50") && !report.contains("drawn→shown p50 -"), "\(report)")
        client.quit()
    }
}

@Suite(.serialized) struct RoomLiveChangeTests {
    private func flat(_ v: UInt8, _ w: Int, _ h: Int) throws -> CVPixelBuffer {
        var img = BGRAImage(width: w, height: h)
        for i in stride(from: 0, to: img.pixels.count, by: 4) { (img.pixels[i], img.pixels[i + 1], img.pixels[i + 2], img.pixels[i + 3]) = (v, v, v, 255) }
        return try H264Encoder.pixelBuffer(img)
    }

    /// The manager app adds a window while the room streams: no reconfigure, the next frames show both, and a
    /// reorder keeps each window's picture (pictures go by id, not by slot).
    @Test func windowsChangeWithoutRestarting() async throws {
        let port = UInt16.random(in: 60001...63000)
        let bridge = try FakeBridge(port: port)
        let lock = NSLock()
        nonisolated(unsafe) var last: BGRAImage?
        bridge.onShown = { img, _ in lock.withLock { last = img } }
        try bridge.start()
        defer { bridge.stop() }
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        let one = RoomLayout(sizes: [(400, 300)], gapDegrees: 2)
        let room = RoomStreamer(client: client, layout: one, ids: ["a"])
        try await room.start(bitRate: 8_000_000)
        room.picture(id: "a", try flat(200, 400, 300))
        try await Task.sleep(for: .milliseconds(400))
        func grey(_ x: Int, _ y: Int) -> Int { lock.withLock { last.map { Int($0.pixels[$0.offset(x, y) + 1]) } ?? -1 } }
        #expect(grey(960, 540) > 180)                                         // alone, straight ahead

        let two = RoomLayout(sizes: [(400, 300), (400, 300)], gapDegrees: 2)   // ≈ ±5°: x ≈ 710 and 1210
        room.setRoom(two, ids: ["a", "b"])
        room.picture(id: "b", try flat(100, 400, 300))
        try await Task.sleep(for: .milliseconds(400))
        #expect(grey(710, 540) > 180)
        #expect(grey(1210, 540) > 80 && grey(1210, 540) < 120)

        room.setRoom(two, ids: ["b", "a"])                                    // swapped: pictures follow their window
        try await Task.sleep(for: .milliseconds(400))
        #expect(grey(710, 540) > 80 && grey(710, 540) < 120)
        #expect(grey(1210, 540) > 180)
        room.picture(id: "gone", try flat(0, 400, 300))                       // a removed window's late frame: ignored
        #expect(bridge.pane == nil)
        client.quit()
    }
}
