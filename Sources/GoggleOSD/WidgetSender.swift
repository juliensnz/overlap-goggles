import Foundation

/// The lap widget on the goggles: race and settings in, pane video out. Ticks at 30 Hz and encodes only when the
/// look changes, so the running clock costs 10 frames a second and an animation 30 while it plays. A new placement
/// moves the pane (the decoder keeps running); a new size (layout, or the summary after the race) reconfigures it.
public final class WidgetSender: @unchecked Sendable {   // its state lives on `work`
    public static let tickHz = 30.0

    /// The clock passes are given on (seconds).
    public static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    public let client: BridgeClient
    public private(set) var pane: Pane
    public private(set) var framesSent = 0
    public private(set) var framesShown = 0
    public private(set) var reconfigures = 0
    public var log: ((String) -> Void)?

    private let work = DispatchQueue(label: "goggle-osd.widget")
    private var race = LapRace()
    private var settings: WidgetSettings
    private var encoder: H264Encoder?
    private var timer: DispatchSourceTimer?
    private var lastShown: WidgetLook?
    private var needKey = true
    private var lastKeyAt: TimeInterval = 0
    private var sentSinceReport = 0
    private var firstUnreportedAt: TimeInterval?
    /// A Configure for a new size is in flight: no video until it is acknowledged.
    private var reconfiguring = false

    public init(client: BridgeClient, settings: WidgetSettings = WidgetSettings()) {
        self.client = client
        self.settings = settings
        let size = settings.paneSize(summary: false)
        let o = settings.placement.origin(width: size.width, height: size.height)
        pane = Pane(x: UInt32(o.x), y: UInt32(o.y), width: UInt32(size.width), height: UInt32(size.height), format: .packedAlpha)
    }

    /// Configures the pane and starts ticking. Call after `client.connect()`.
    /// `guiOpacity`: DJI's own UI over the pane (255 to fly: live video, the widget, then DJI's OSD on top).
    public func start(race: LapRace = LapRace(), guiOpacity: UInt32? = 255) async throws {
        client.onEvent = { [weak self] event in self?.work.async { self?.handle(event) } }
        client.onPaneMoved = { [weak self] pane, _ in self?.work.async { self?.moved(pane) } }
        work.sync { self.race = race }
        pane = target(for: race, at: Self.now())
        try await client.configure(Configure(codec: .h264, pane: pane))
        if let guiOpacity, guiOpacity > 0 { try await client.setGuiAlpha(guiOpacity) }
        try work.sync {
            encoder = try H264Encoder(width: pane.encodedWidth, height: Int(pane.height))
            needKey = true
            lastShown = nil
        }
        let t = DispatchSource.makeTimerSource(queue: work)
        t.schedule(deadline: .now(), repeating: 1 / Self.tickHz, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// Stops ticking (the pane keeps its last picture until the client quits).
    public func stop() {
        work.sync { timer?.cancel(); timer = nil }
    }

    /// The race as it stands now (a pass, a finish, a new PB from the phone…).
    public func update(_ race: LapRace) {
        work.async { self.race = race; self.tick() }
    }

    /// New settings: moves or resizes the pane as needed and redraws.
    public func apply(_ settings: WidgetSettings) {
        work.async { self.settings = settings; self.lastShown = nil; self.tick() }
    }

    /// Waits until everything queued so far ran (tests, and before quitting).
    public func flush() { work.sync {} }

    /// The pane this race needs now: the layout's size, or the summary's, at the chosen placement.
    private func target(for race: LapRace, at now: Double) -> Pane {
        let size = settings.paneSize(summary: race.isOver(at: now))
        let o = settings.placement.origin(width: size.width, height: size.height)
        return Pane(x: UInt32(o.x), y: UInt32(o.y), width: UInt32(size.width), height: UInt32(size.height), format: .packedAlpha)
    }

    private func tick() {
        guard encoder != nil, !reconfiguring else { return }
        let now = Self.now()
        let want = target(for: race, at: now)
        if want.width != pane.width || want.height != pane.height { return reconfigure(to: want) }
        if want.x != pane.x || want.y != pane.y { client.movePane(x: want.x, y: want.y) }
        send(WidgetLook.make(race, at: now, settings: settings), force: false)
    }

    private func reconfigure(to new: Pane) {
        reconfiguring = true
        reconfigures += 1
        log?("widget pane \(new.width)x\(new.height)+\(new.x)+\(new.y)")
        Task {
            do {
                try await client.configure(Configure(codec: .h264, pane: new))
                let encoder = try H264Encoder(width: new.encodedWidth, height: Int(new.height))
                work.async {
                    (self.pane, self.encoder, self.needKey, self.lastShown, self.reconfiguring) = (new, encoder, true, nil, false)
                    self.tick()
                }
            } catch {
                log?("widget reconfigure failed: \(error)")
                work.async { self.reconfiguring = false }
            }
        }
    }

    private func send(_ look: WidgetLook, force: Bool) {
        guard let encoder else { return }
        let now = Date.timeIntervalSinceReferenceDate
        // Bridge rule: ≥ 4 access units, the first > 200 ms ago, and no Frame back → send a keyframe.
        if let first = firstUnreportedAt, sentSinceReport >= 4, now - first > 0.2 { requestKey(now) }
        guard force || look != lastShown || needKey else { return }
        let key = needKey
        do {
            let image = LapWidgetRenderer.render(look)
            guard image.width == Int(pane.width), image.height == Int(pane.height) else { return }
            let au = try encoder.encode(AlphaPacking.pack(image), forceKey: key)
            guard client.sendVideo(au) else { return }
            if au.key { needKey = false; lastKeyAt = now }
            lastShown = look
            framesSent += 1
            sentSinceReport += 1
            if firstUnreportedAt == nil { firstUnreportedAt = now }
        } catch {
            log?("encode failed: \(error)")
        }
    }

    private func moved(_ moved: Pane) {
        pane = moved
        // The bridge dropped queued video and waits for a keyframe; the plane keeps the last picture meanwhile.
        needKey = true
        if let look = lastShown { send(look, force: true) }
    }

    private func requestKey(_ now: TimeInterval) {
        guard now - lastKeyAt >= 0.25 else { return }   // one per 250 ms at most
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
            if !line.hasPrefix("configure:") { log?("bridge: \(line)") }
            if line.contains("keyframe") || line.contains("overflow") { requestKey(now) }
        case .keyRequest:
            requestKey(now)
        default:
            break
        }
    }
}
