import Foundation

/// A made-up race, to drive the OSD end to end before the phone sends real lap events.
public enum FakeRace {
    /// Plausible whoop laps around 13 s, with one slow lap and one new best.
    public static let laps: [Double] = [13.42, 12.97, 14.88, 12.61, 12.84, 13.05, 12.55, 13.30]

    public static func fly(host: String, port: UInt16, origin: (x: UInt32, y: UInt32), laps count: Int,
                           speed: Double, guiOpacity: UInt32? = nil, log: @escaping (String) -> Void = { print($0) }) async throws {
        let client = BridgeClient(host: host, port: port)
        let info = try await client.connect()
        log("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight) flags \(info.flags.rawValue)")
        let sender = OSDSender(client: client, origin: origin)
        sender.log = log
        try await sender.start(guiOpacity: guiOpacity)
        if let guiOpacity { log("goggles UI shown at \(guiOpacity)/255") }
        log("pane \(sender.pane.width)x\(sender.pane.height)+\(sender.pane.x)+\(sender.pane.y) configured")

        var state = LapOSDState(phase: .ready, lapsTotal: count)
        sender.show(state)
        try await Task.sleep(for: .seconds(2 / speed))
        state.phase = .racing(currentLap: 0)
        for i in 0..<count {
            let lap = laps[i % laps.count]
            var t = 0.0
            while t < lap {
                state.phase = .racing(currentLap: t)
                sender.show(state)
                try await Task.sleep(for: .milliseconds(Int(100 / speed)))
                t += 0.1
            }
            state = state.addingLap(lap)
            sender.show(state)
            log("lap \(i + 1): \(OSDTime.lap(lap))")
        }
        try await Task.sleep(for: .seconds(3 / speed))
        sender.flush()
        log("sent \(sender.framesSent) frames, \(sender.framesShown) shown")
        client.quit()
        try await Task.sleep(for: .milliseconds(300))
    }
}

/// `goggle-osd render`: the pane for a few states, as PNGs, to judge the look without any goggles.
public enum RenderSamples {
    public static let states: [(String, LapOSDState)] = {
        let ready = LapOSDState(phase: .ready, lapsTotal: 5)
        var racing = LapOSDState(phase: .racing(currentLap: 0), lapsTotal: 5).addingLap(13.42).addingLap(12.97)
        racing.phase = .racing(currentLap: 7.3)
        var slower = racing.addingLap(14.88)
        slower.phase = .racing(currentLap: 2.1)
        let done = slower.addingLap(12.61).addingLap(12.84)
        return [("1-ready", ready), ("2-racing-new-best", racing), ("3-racing-slower", slower), ("4-finished", done)]
    }()

    public static func write(to dir: URL, background: URL?) throws {
        let renderer = LapOSDRenderer()
        let (w, h) = (BridgeProtocol.panelWidth, BridgeProtocol.panelHeight)
        let panel = background.flatMap { BGRAImage.load($0, width: w, height: h) } ?? FakeBridge.fpvBackground(width: w, height: h)
        let encoder = try H264Encoder(width: renderer.width * 2, height: renderer.height)
        let (x, y) = (Int(OSDSender.defaultOrigin.x), Int(OSDSender.defaultOrigin.y))
        for (name, state) in states {
            let pane = renderer.render(state)
            let packed = AlphaPacking.pack(pane)
            try BGRAImage.checkerboard(width: pane.width, height: pane.height).compositing(pane, x: 0, y: 0)
                .writePNG(to: dir.appendingPathComponent("\(name)-pane.png"))
            try packed.writePNG(to: dir.appendingPathComponent("\(name)-packed.png"))
            // Through the real codec, as the goggles would get it.
            let decoder = H264Decoder()
            let au = try encoder.encode(packed, forceKey: true)
            guard let decoded = try decoder.decode(au.bytes) else { throw VideoError.noOutput }
            try panel.compositing(AlphaPacking.unpack(decoded), x: x, y: y)
                .writePNG(to: dir.appendingPathComponent("\(name)-goggles.png"))
        }
    }
}
