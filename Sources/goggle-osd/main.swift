import CoreGraphics
import Foundation
import GoggleOSD

let usage = """
goggle-osd: OverLap's lap-time OSD for rooted DJI Goggles 3 (tinkerglass pcdisplay_bridge, protocol v4)

  render [--out DIR] [--background IMAGE]
        Sample panes as PNGs: the pane, the packed frame the bridge receives, and the pane over a goggles view.
  fake-bridge [--port 42420] [--out DIR] [--background IMAGE]
        Stand-in for the goggles: speaks the bridge side, decodes the video, writes what the goggles would show.
  send [--host 127.0.0.1] [--port 42420] [--pane X,Y] [--laps 5] [--speed 1] [--gui-opacity 0-255]
        Connects to a bridge (fake, or the goggles through `adb forward tcp:42420 tcp:42420`) and flies a fake race.
  doctor [--serial S] [--adb PATH] [--toolya PATH] [--no-toolya]
        Checks the goggles over USB: adb, root (runs `toolya adb` when ADB is off), firmware, tinkerglass, PC Display.
  fly [doctor options] [--port 42420] [--pane X,Y] [--laps 5] [--speed 1] [--gui-opacity 0-255]
        doctor, then starts the bridge on the goggles (-1 -H -p PORT), forwards the port, flies a fake race, cleans up.
        Stationary goggles only for now.
\(WidgetCommand.usage)
  pin [doctor options] [--port 42420] [--seconds 60] [--ppd 49.5] [--predict MS] [--gui-opacity 0-255] [--host H]
        Head-tracking test for a virtual desktop: the lap card stays put in the room while the head turns (the pane
        moves against the head pose, predicted --predict ms ahead, default 30). With --host, talks to that bridge (fake-bridge) instead of starting one.
        Stationary goggles only.
  desk [doctor options] [--window NAME] [--size 1280x720] [--fps 60] [--seconds 120] [--predict 30] [--deadband 2]
       [--motion-keys 15] [--mbps 8] [--gui-opacity 0-255] [--host H]
        Virtual-desktop test: the main display, or the largest window whose app name or title contains NAME, in a
        head-pinned pane. Needs Screen Recording permission for the app the command runs in.
  room --window A --window B [...] [--size 1280x720] [--gap 4] [--fps 60] [--seconds 120] [--predict 40] [--mbps 20]
       [--transport usb|tcp] [doctor options] [--gui-opacity 0-255] [--host H --port P]
        Several windows side by side around you (left to right in the order given), the Mac drawing the whole view
        for each head pose as full-screen video. USB bulk transport by default on the goggles.
  stereo [doctor options] [--seconds 60] [--fps 30] [--mbps 10] [--swing 20] [--probe] [--window NAME [--converge PX]] [--transport usb|tcp] [--host H --port P]
        EXPERIMENTAL 3D test: a 2560x720 side-by-side pattern (1280x720 per eye) in the bridge's stereo layout, which
        switches the goggles' display to DJI's 3D timing. Shows which eye is which, the eye's edges, bars at fixed
        depths and the lap card swinging in depth (--swing px of disparity). Stationary goggles only.
        --probe: four labelled 640-px columns A|B|C|D instead, to see which part of the frame each eye gets.
        --window NAME sends that window instead, already side by side: an Unreal sim (TRYP FPV) started with
        `-emulatestereo -windowed -ResX=2048 -ResY=576`. Use --fps 60 and --mbps 20 for a sim. --converge PX moves the
        two views towards each other (type a new value + Enter while it runs).
"""

setlinebuf(stdout)
// Connect to the window server from the main thread: the first CoreGraphics session use from a background thread
// (ScreenCaptureKit's capture, started from a Task) aborts with "CGS_REQUIRE_INIT".
_ = CGMainDisplayID()
var args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// `--gui-opacity 0…255`: DJI's own UI (menus, OSD) over the pane; hidden when absent.
var guiOpacity: UInt32? { option("--gui-opacity").flatMap { UInt32($0) }.map { min($0, 255) } }

func setupOptions() -> GogglesSetup.Options {
    var o = GogglesSetup.Options()
    o.serial = option("--serial")
    o.adbPath = option("--adb")
    o.toolyaPath = option("--toolya")
    o.useToolya = !args.contains("--no-toolya")
    return o
}

/// `--host H`: a bridge already listening (fake-bridge). Otherwise: setup checks, the bridge started on the goggles,
/// and a client on USB bulk (`--transport tcp` for adb forward).
func goggles(_ command: String, headTracking: Bool) -> (BridgeClient, BridgeLauncher?) {
    let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
    if let host = option("--host") { return (BridgeClient(host: host, port: port), nil) }
    let setup = GogglesSetup(options: setupOptions())
    setup.log = { print($0) }
    guard setup.prepare().ready, let adb = setup.adb else { fail("\nnot ready:\n" + setup.report.text) }
    let l = BridgeLauncher(adb: adb, runner: ProcessRunner(), port: port, arhomeBefore: setup.arhomeBefore)
    l.headTracking = headTracking
    l.log = { print($0) }
    do { try l.launch() } catch { l.stop(); fail("\(command): \(error)") }
    if option("--transport") == "tcp" { return (BridgeClient(host: "127.0.0.1", port: port), l) }
    do {
        let client = BridgeClient(usb: try USBBulkPipe(serial: option("--serial")))
        print("transport: USB bulk (tinkerglass video interface)")
        return (client, l)
    } catch { l.stop(); fail("\(command): \(error)") }
}

let outDir = URL(fileURLWithPath: option("--out") ?? "osd-out", isDirectory: true)
let background = option("--background").map { URL(fileURLWithPath: $0) }

do {
    switch command {
    case "render":
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        try RenderSamples.write(to: outDir, background: background)
        print("wrote \(outDir.path)")
    case "fake-bridge":
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
        let bridge = try FakeBridge(port: port, outDir: outDir, background: background)
        bridge.log = { print($0) }
        try bridge.start()
        print("fake bridge on 127.0.0.1:\(port), snapshots in \(outDir.path)")
        dispatchMain()
    case "send":
        let host = option("--host") ?? "127.0.0.1"
        let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
        let laps = Int(option("--laps") ?? "") ?? 5
        let speed = Double(option("--speed") ?? "") ?? 1
        var origin = OSDSender.defaultOrigin
        if let p = option("--pane")?.split(separator: ",").compactMap({ UInt32($0) }), p.count == 2 { origin = (p[0], p[1]) }
        let task = Task {
            do {
                try await FakeRace.fly(host: host, port: port, origin: origin, laps: laps, speed: speed, guiOpacity: guiOpacity)
                exit(0)
            } catch { fail("send: \(error)") }
        }
        _ = task
        dispatchMain()
    case "doctor":
        let setup = GogglesSetup(options: setupOptions())
        setup.log = { print($0) }
        let report = setup.prepare()
        print(report.ready ? "\nready for a bridge" : "\nnot ready:\n" + report.text)
        exit(report.ready ? 0 : 1)
    case "fly":
        let setup = GogglesSetup(options: setupOptions())
        setup.log = { print($0) }
        guard setup.prepare().ready, let adb = setup.adb else { fail("\nnot ready:\n" + setup.report.text) }
        let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
        let launcher = BridgeLauncher(adb: adb, runner: ProcessRunner(), port: port, arhomeBefore: setup.arhomeBefore)
        launcher.log = { print($0) }
        do { try launcher.launch() } catch { launcher.stop(); throw error }
        let laps = Int(option("--laps") ?? "") ?? 5
        let speed = Double(option("--speed") ?? "") ?? 1
        var origin = OSDSender.defaultOrigin
        if let p = option("--pane")?.split(separator: ",").compactMap({ UInt32($0) }), p.count == 2 { origin = (p[0], p[1]) }
        let task = Task {
            var failure: Error?
            do { try await FakeRace.fly(host: "127.0.0.1", port: port, origin: origin, laps: laps, speed: speed, guiOpacity: guiOpacity) } catch { failure = error }
            launcher.stop()
            if let failure { fail("fly: \(failure)") }
            exit(0)
        }
        _ = task
        dispatchMain()
    case "widget", "widget-render":
        WidgetCommand.run(command, args, setup: setupOptions)
    case "pin":
        let seconds = Double(option("--seconds") ?? "") ?? 60
        let ppd = Double(option("--ppd") ?? "") ?? 49.5
        let lead = Double(option("--predict") ?? "") ?? 30
        let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
        var launcher: BridgeLauncher?
        if option("--host") == nil {
            let setup = GogglesSetup(options: setupOptions())
            setup.log = { print($0) }
            guard setup.prepare().ready, let adb = setup.adb else { fail("\nnot ready:\n" + setup.report.text) }
            let l = BridgeLauncher(adb: adb, runner: ProcessRunner(), port: port, arhomeBefore: setup.arhomeBefore)
            l.headTracking = true
            l.log = { print($0) }
            do { try l.launch() } catch { l.stop(); throw error }
            launcher = l
        }
        let host = option("--host") ?? "127.0.0.1"
        let task = Task {
            var failure: Error?
            do {
                try await PinTest.run(host: host, port: port, seconds: seconds, pixelsPerDegree: ppd, leadMs: lead, guiOpacity: guiOpacity)
            } catch { failure = error }
            launcher?.stop()
            if let failure { fail("pin: \(failure)") }
            exit(0)
        }
        _ = task
        dispatchMain()
    case "desk":
        var o = DeskTest.Options()
        if let size = option("--size")?.split(separator: "x").compactMap({ Int($0) }), size.count == 2 { (o.width, o.height) = (size[0], size[1]) }
        o.window = option("--window")
        o.fps = Int(option("--fps") ?? "") ?? o.fps
        o.seconds = Double(option("--seconds") ?? "") ?? o.seconds
        o.leadMs = Double(option("--predict") ?? "") ?? o.leadMs
        o.pixelsPerDegree = Double(option("--ppd") ?? "") ?? o.pixelsPerDegree
        o.deadbandPx = Int(option("--deadband") ?? "") ?? o.deadbandPx
        o.motionKeysPerSecond = Double(option("--motion-keys") ?? "") ?? o.motionKeysPerSecond
        o.bitRate = (Int(option("--mbps") ?? "") ?? 8) * 1_000_000
        o.guiOpacity = guiOpacity
        if let problem = Pane(x: 0, y: 0, width: UInt32(o.width), height: UInt32(o.height), format: .opaque).validationError() {
            fail("desk: --size \(o.width)x\(o.height): \(problem)")
        }
        if let query = o.window {
            // Before starting anything on the goggles: the window exists and capture is allowed.
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var problem: Error?
            Task { do { _ = try await ScreenSource.findWindow(query) } catch { problem = error }; done.signal() }
            done.wait()
            if let problem { fail("desk: \(problem)") }
        }
        let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
        var launcher: BridgeLauncher?
        if option("--host") == nil {
            let setup = GogglesSetup(options: setupOptions())
            setup.log = { print($0) }
            guard setup.prepare().ready, let adb = setup.adb else { fail("\nnot ready:\n" + setup.report.text) }
            let l = BridgeLauncher(adb: adb, runner: ProcessRunner(), port: port, arhomeBefore: setup.arhomeBefore)
            l.headTracking = true
            l.log = { print($0) }
            do { try l.launch() } catch { l.stop(); throw error }
            launcher = l
        }
        let host = option("--host") ?? "127.0.0.1"
        let options = o
        let task = Task {
            var failure: Error?
            do { try await DeskTest.run(host: host, port: port, options: options) } catch { failure = error }
            launcher?.stop()
            if let failure { fail("desk: \(failure)") }
            exit(0)
        }
        _ = task
        dispatchMain()
    case "room":
        var o = RoomTest.Options()
        var i = 0
        while i < args.count { if args[i] == "--window", i + 1 < args.count { o.windows.append(args[i + 1]); i += 1 }; i += 1 }
        guard !o.windows.isEmpty else { fail("room: name at least one --window") }
        if let size = option("--size")?.split(separator: "x").compactMap({ Int($0) }), size.count == 2 { (o.width, o.height) = (size[0], size[1]) }
        o.gapDegrees = Double(option("--gap") ?? "") ?? o.gapDegrees
        o.fps = Int(option("--fps") ?? "") ?? o.fps
        o.seconds = Double(option("--seconds") ?? "") ?? o.seconds
        o.leadMs = Double(option("--predict") ?? "") ?? o.leadMs
        o.pixelsPerDegree = Double(option("--ppd") ?? "") ?? o.pixelsPerDegree
        o.bitRate = (Int(option("--mbps") ?? "") ?? 20) * 1_000_000
        o.guiOpacity = guiOpacity
        // Windows before the goggles: a missing one stops here, before anything starts on the goggles.
        do {
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var problem: Error?
            let queries = o.windows
            Task {
                do { try await ScreenSource.checkWindows(queries) } catch { problem = error }
                done.signal()
            }
            done.wait()
            if let problem { fail("room: \(problem)") }
        }
        let (client, launcher) = goggles("room", headTracking: true)
        let options = o
        let task = Task {
            var failure: Error?
            do { try await RoomTest.run(client: client, options: options) } catch { failure = error }
            launcher?.stop()
            if let failure { fail("room: \(failure)") }
            exit(0)
        }
        _ = task
        dispatchMain()
    case "stereo":
        var o = StereoTest.Options()
        o.seconds = Double(option("--seconds") ?? "") ?? o.seconds
        o.fps = min(Int(option("--fps") ?? "") ?? o.fps, 60)
        o.bitRate = (Int(option("--mbps") ?? "") ?? 10) * 1_000_000
        o.swing = Double(option("--swing") ?? "") ?? o.swing
        o.window = option("--window")
        o.probe = args.contains("--probe")
        o.converge = Int(option("--converge") ?? "") ?? 0
        // The window before the goggles: a missing one stops here, before anything starts on the goggles.
        if let query = o.window {
            let done = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var problem: Error?
            Task {
                do { try await ScreenSource.checkWindows([query]) } catch { problem = error }
                done.signal()
            }
            done.wait()
            if let problem { fail("stereo: \(problem)") }
        }
        let (client, launcher) = goggles("stereo", headTracking: false)
        let options = o
        let task = Task {
            var failure: Error?
            do { try await StereoTest.run(client: client, options: options) } catch { failure = error }
            launcher?.stop()
            if let failure { fail("stereo: \(failure)") }
            exit(0)
        }
        _ = task
        dispatchMain()
    default:
        print(usage)
        exit(2)
    }
} catch {
    fail("\(command): \(error)")
}
