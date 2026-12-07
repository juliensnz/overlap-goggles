import Foundation

/// Lap-time state in, pane video out: renders, packs, encodes and sends only when the pane's text changes,
/// and follows the bridge's keyframe rules (bridge.md "Keyframe requests").
public final class OSDSender {
    /// Top centre, clear of the horizon line and of Betaflight's usual top-corner elements.
    public static let defaultOrigin: (x: UInt32, y: UInt32) = (680, 48)

    public let client: BridgeClient
    public let renderer: LapOSDRenderer
    /// Where the pane is now (moves update x and y).
    public private(set) var pane: Pane
    private let work = DispatchQueue(label: "goggle-osd.sender")
    private var encoder: H264Encoder?
    /// What is on screen: the text, and where the card sits inside the pane (off-centre only when sliding off an edge).
    private struct Shown: Equatable { var lines: OSDLines; var dx = 0, dy = 0 }
    private var lastShown: Shown?
    private var needKey = true
    private var lastKeyAt: TimeInterval = 0
    private var sentSinceReport = 0
    private var firstUnreportedAt: TimeInterval?
    public private(set) var framesSent = 0
    public private(set) var framesShown = 0
    public private(set) var moves = 0
    /// Configure round trips of the acknowledged moves, µs (for the pin test's numbers).
    public private(set) var moveRTTs = [UInt64]()
    public var log: ((String) -> Void)?
    /// Head pose samples (yaw, pitch, roll in degrees, goggles' µs) while head tracking is on. On the sender's queue.
    public var onPose: ((Float, Float, Float, UInt64) -> Void)?
    /// Re-send the picture as a keyframe after each move. Needed only when the content changes while the pane moves:
    /// the bridge keeps showing the last picture through a move, and holding moves for keyframes slows them down.
    public var keyAfterMove = false

    public init(client: BridgeClient, renderer: LapOSDRenderer = LapOSDRenderer(),
                origin: (x: UInt32, y: UInt32) = OSDSender.defaultOrigin) {
        self.client = client
        self.renderer = renderer
        pane = Pane(x: origin.x, y: origin.y, width: UInt32(renderer.width), height: UInt32(renderer.height),
                    format: .packedAlpha)
    }

    /// Configures the transparent pane. Call after `client.connect()`.
    /// `guiOpacity`: show the goggles' own UI (DJI's OSD) over the pane at that opacity; nil leaves it hidden.
    public func start(opacity: UInt32? = nil, guiOpacity: UInt32? = nil) async throws {
        client.onEvent = { [weak self] event in self?.work.async { self?.handle(event) } }
        client.onPaneMoved = { [weak self] pane, rtt in self?.work.async { self?.moved(pane, rttUs: rtt) } }
        client.holdMovesForKeyframe = keyAfterMove
        try await client.configure(Configure(codec: .h264, pane: pane))
        if let opacity { try await client.setPaneAlpha(opacity) }
        if let guiOpacity, guiOpacity > 0 { try await client.setGuiAlpha(guiOpacity) }
        try work.sync {
            encoder = try H264Encoder(width: pane.encodedWidth, height: Int(pane.height))
            needKey = true
            lastShown = nil
        }
    }

    /// Shows `state`. Cheap when nothing visible changed.
    public func show(_ state: LapOSDState) {
        show(state, offset: (0, 0))
    }

    /// Shows `state` with the card shifted by `offset` inside the pane, transparent around it: how a pinned card
    /// slides off the panel edge, since the pane itself can't leave the panel.
    public func show(_ state: LapOSDState, offset: (dx: Int, dy: Int)) {
        let shown = Shown(lines: state.lines, dx: offset.dx, dy: offset.dy)
        work.async { self.send(shown, force: false) }
    }

    /// Moves the pane (latest wins); the frame on screen is re-sent as a keyframe once the bridge has moved it.
    public func move(x: UInt32, y: UInt32) {
        client.movePane(x: x, y: y)
    }

    /// Takes and clears the move round trips gathered since the last call.
    public func takeMoveRTTs() -> [UInt64] {
        work.sync { defer { moveRTTs.removeAll() }; return moveRTTs }
    }

    private func moved(_ pane: Pane, rttUs: UInt64) {
        self.pane = pane
        moves += 1
        moveRTTs.append(rttUs)
        // The bridge discarded queued video and waits for a keyframe; the plane keeps showing the last picture.
        needKey = true
        if keyAfterMove { resend() }
    }

    /// Waits until everything queued so far was sent (tests, and before quitting).
    public func flush() { work.sync {} }

    private func send(_ shown: Shown, force: Bool) {
        guard let encoder else { return }
        let now = Date.timeIntervalSinceReferenceDate
        // Bridge rule: ≥ 4 access units, the first > 200 ms ago, and no Frame back → send a keyframe.
        if let first = firstUnreportedAt, sentSinceReport >= 4, now - first > 0.2 { requestKey(now) }
        guard force || shown != lastShown || (needKey && keyAfterMove) else { return }
        let key = needKey
        do {
            var image = renderer.render(shown.lines)
            if shown.dx != 0 || shown.dy != 0 { image = image.shifted(dx: shown.dx, dy: shown.dy) }
            let au = try encoder.encode(AlphaPacking.pack(image), forceKey: key)
            guard client.sendVideo(au) else { return }
            if au.key { needKey = false; lastKeyAt = now }
            lastShown = shown
            framesSent += 1
            sentSinceReport += 1
            if firstUnreportedAt == nil { firstUnreportedAt = now }
        } catch {
            log?("encode failed: \(error)")
        }
    }

    private func requestKey(_ now: TimeInterval) {
        guard now - lastKeyAt >= 0.25 else { return }   // rate limit: one per 250 ms
        needKey = true
        sentSinceReport = 0
        firstUnreportedAt = nil
    }

    private func handle(_ event: BridgeMessage) {
        let now = Date.timeIntervalSinceReferenceDate
        switch event {
        case .frame:
            framesShown += 1
            sentSinceReport = 0
            firstUnreportedAt = nil
        case .log(let line):
            if !line.hasPrefix("configure:") { log?("bridge: \(line)") }   // one per pane move
            if line.contains("keyframe") || line.contains("overflow") { requestKey(now); resend() }
        case .pose(let yaw, let pitch, let roll, let deviceUs):
            onPose?(yaw, pitch, roll, deviceUs)
        case .keyRequest:
            requestKey(now)
            resend()
        default:
            break
        }
    }

    /// A keyframe of what is on screen now, without waiting for the next change.
    private func resend() {
        if let shown = lastShown, needKey { send(shown, force: true) }
    }
}
