import Foundation
import Testing
@testable import GoggleOSD

@Suite struct VideoTests {
    /// The whole pane path through the real codec: what the bridge reconstructs is close to what was drawn.
    @Test func packedPaneSurvivesH264() throws {
        let renderer = LapOSDRenderer()
        let pane = renderer.render(LapOSDState(phase: .racing(currentLap: 7.3), lastLap: 12.97, lastDelta: -0.45))
        let encoder = try H264Encoder(width: pane.width * 2, height: pane.height)
        let au = try encoder.encode(AlphaPacking.pack(pane), forceKey: true)
        #expect(au.key)
        let nals = H264Decoder.nalUnits(au.bytes).map { $0.first! & 0x1F }
        #expect(nals.prefix(2) == [7, 8])                 // SPS and PPS in front of the keyframe
        let decoded = try #require(try H264Decoder().decode(au.bytes))
        let back = AlphaPacking.unpack(decoded)
        #expect(back.width == pane.width && back.height == pane.height)
        // Alpha: limited-range luma round trip plus compression, a few levels off at most on average.
        var err = 0
        for i in stride(from: 3, to: pane.pixels.count, by: 4) { err += abs(Int(pane.pixels[i]) - Int(back.pixels[i])) }
        let meanAlphaError = Double(err) / Double(pane.width * pane.height)
        #expect(meanAlphaError < 6, "mean alpha error \(meanAlphaError)")
        #expect(back.alpha(0, 0) < 12)                    // corners stay transparent
        #expect(back.alpha(pane.width / 2, 4) > 100)      // the card stays a card
    }

    @Test func deltaFramesDecodeAfterAKeyframe() throws {
        let renderer = LapOSDRenderer()
        let encoder = try H264Encoder(width: renderer.width * 2, height: renderer.height)
        let decoder = H264Decoder()
        for (i, t) in [1.0, 1.1, 1.2, 1.3].enumerated() {
            let au = try encoder.encode(AlphaPacking.pack(renderer.render(LapOSDState(phase: .racing(currentLap: t)))),
                                        forceKey: i == 0)
            #expect(au.key == (i == 0))
            #expect(try decoder.decode(au.bytes) != nil)
        }
    }
}

/// The client against the fake bridge over real TCP on loopback.
@Suite(.serialized) struct SessionTests {
    private static func port() -> UInt16 { UInt16.random(in: 43000...48000) }

    private final class Shown: @unchecked Sendable {
        let lock = NSLock()
        var panes = [(BGRAImage, Pane?)]()
        func add(_ p: BGRAImage, _ c: Pane?) { lock.withLock { panes.append((p, c)) } }
        var count: Int { lock.withLock { panes.count } }
        var last: (BGRAImage, Pane?)? { lock.withLock { panes.last } }
    }

    private func waitUntil(_ timeout: Double = 5, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() && Date() < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func osdSessionShowsThePaneOnTheFakeGoggles() async throws {
        let port = Self.port()
        let bridge = try FakeBridge(port: port)
        let shown = Shown()
        bridge.onShown = { shown.add($0, $1) }
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(100))

        let client = BridgeClient(host: "127.0.0.1", port: port)
        let info = try await client.connect()
        #expect(info.version == 4 && info.flags.contains(.paneBGRA))
        let sender = OSDSender(client: client)
        try await sender.start(opacity: 230, guiOpacity: 255)

        var state = LapOSDState(phase: .ready, lapsTotal: 3)
        sender.show(state)
        sender.show(state)                                // unchanged: not sent again
        state = state.addingLap(12.5)
        sender.show(state)
        sender.flush()
        #expect(sender.framesSent == 2)
        try await waitUntil { shown.count >= 2 && sender.framesShown >= 2 }
        #expect(shown.count == 2)
        #expect(sender.framesShown == 2)
        let (pane, config) = try #require(shown.last)
        #expect(config == sender.pane)
        #expect(pane.width == 560 && pane.height == 128)
        #expect(pane.alpha(pane.width / 2, 4) < 140)      // pane opacity 230/255 applied on the card
        try await waitUntil { client.clockOffsetUs != nil }
        let offset = try #require(client.clockOffsetUs)
        #expect(abs(offset - 5_000_000) < 50_000)          // the fake's clock is 5 s ahead
        client.quit()
    }

    @Test func videoIsNeverSentBeforeConfigureIsAcknowledged() async throws {
        let port = Self.port()
        let bridge = try FakeBridge(port: port)
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(100))
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        #expect(!client.sendVideo(AccessUnit(bytes: [0, 0, 0, 1, 0x65], key: true)))
        client.quit()
    }

    @Test func badPanesAreRefusedBeforeTheyLeaveTheMac() async throws {
        let port = Self.port()
        let bridge = try FakeBridge(port: port)
        bridge.flags = [.paneOpaque]                        // a bridge without packed-alpha panes
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(100))
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        await #expect(throws: BridgeClientError.missingCapability("pane packedAlpha")) {
            try await client.configure(Configure(codec: .h264, pane: Pane(x: 0, y: 0, width: 64, height: 64)))
        }
        await #expect(throws: BridgeClientError.self) {
            try await client.configure(Configure(codec: .h264, pane: Pane(x: 0, y: 0, width: 63, height: 64, format: .opaque)))
        }
        // The fake answers 3 to HEVC, like a bridge in a state that can't take it.
        await #expect(throws: BridgeClientError.rejected("Configure", status: 3)) {
            try await client.configure(Configure(codec: .hevc, pane: Pane(x: 0, y: 0, width: 64, height: 64, format: .opaque)))
        }
        client.quit()
    }

    @Test func guiOpacityNeedsTheCapability() async throws {
        let port = Self.port()
        let bridge = try FakeBridge(port: port)
        bridge.flags = [.paneBGRA]                          // a menu-started bridge has no GUI alpha for us
        try bridge.start()
        defer { bridge.stop() }
        try await Task.sleep(for: .milliseconds(100))
        let client = BridgeClient(host: "127.0.0.1", port: port)
        _ = try await client.connect()
        await #expect(throws: BridgeClientError.missingCapability("GUI alpha")) { try await client.setGuiAlpha(255) }
        client.quit()
    }

    @Test func connectTimesOutWithoutABridge() async throws {
        let client = BridgeClient(host: "127.0.0.1", port: Self.port())
        await #expect(throws: (any Error).self) { _ = try await client.connect(timeout: 0.5) }
    }
}
