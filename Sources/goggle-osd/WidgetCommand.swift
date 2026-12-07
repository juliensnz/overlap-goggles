import Foundation
import GoggleOSD

/// `goggle-osd widget` and `widget-render`: the lap widget of the design canvas (layouts, placements, PB moment).
enum WidgetCommand {
    static let usage = """
      widget-render [--out DIR]
            Every widget state (ready, racing, slower, new best, new PB, compact, extended, summary) and the eight
            placements on a goggles view, as PNGs.
      widget [--anchor top|top-left|top-right|left|right|bottom|bottom-left|bottom-right] [--margin 40]
             [--layout compact|standard|extended] [--calm] [--opacity 55] [--laps 5] [--speed 1] [--gui-opacity 0-255]
             [--host H --port P | doctor options] [--transport usb|tcp]
            Flies the sample race (lap 4 beats the PB) with the lap widget. --host talks to a bridge already
            listening (fake-bridge); otherwise doctor, the bridge started on the goggles, and USB bulk.
    """

    static func settings(_ option: (String) -> String?, _ flag: (String) -> Bool) -> WidgetSettings? {
        var s = WidgetSettings()
        if let a = option("--anchor") {
            let key = a.replacingOccurrences(of: "-", with: "").lowercased()
            guard let anchor = WidgetAnchor.allCases.first(where: { $0.rawValue.lowercased() == key }) else { return nil }
            s.placement.anchor = anchor
        }
        if let m = option("--margin").flatMap({ Int($0) }) {
            s.placement.margin = min(max(m, WidgetPlacement.marginRange.lowerBound), WidgetPlacement.marginRange.upperBound)
        }
        if let l = option("--layout") {
            guard let layout = WidgetLayout(rawValue: l) else { return nil }
            s.layout = layout
        }
        if let o = option("--opacity").flatMap({ Double($0) }) {
            s.cardOpacity = min(max(o / 100, WidgetSettings.opacityRange.lowerBound), WidgetSettings.opacityRange.upperBound)
        }
        s.calm = flag("--calm")
        return s
    }

    static func run(_ command: String, _ args: [String], setup: () -> GogglesSetup.Options) -> Never {
        func option(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        func fail(_ message: String) -> Never {
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }

        if command == "widget-render" {
            let out = URL(fileURLWithPath: option("--out") ?? "widget-out", isDirectory: true)
            do { try WidgetSamples.write(to: out) } catch { fail("widget-render: \(error)") }
            print("wrote \(out.path)")
            exit(0)
        }

        guard let settings = settings(option, { args.contains($0) }) else {
            fail("widget: unknown --anchor or --layout\n" + usage)
        }
        let laps = Int(option("--laps") ?? "") ?? 5
        let speed = Double(option("--speed") ?? "") ?? 1
        let gui = option("--gui-opacity").flatMap { UInt32($0) }.map { min($0, 255) } ?? 255
        let port = UInt16(option("--port") ?? "") ?? BridgeProtocol.defaultPort
        let host = option("--host")
        let serial = setup().serial
        let transport: GogglesLink.Transport = option("--transport") == "tcp" ? .tcp : .usb
        Task {
            var failure: Error?
            var link: GogglesLink?
            do {
                let l = try GogglesLink.open(transport: transport, host: host, port: port, serial: serial, headTracking: false) { print($0) }
                link = l
                let info = try await l.client.connect()
                print("bridge v\(info.version) \(info.framebufferWidth)x\(info.framebufferHeight)")
                let sender = WidgetSender(client: l.client, settings: settings)
                sender.log = { print($0) }
                try await sender.start(guiOpacity: gui)
                print("widget \(settings.layout.rawValue) at \(settings.placement.anchor.label.lowercased()), pane \(sender.pane.width)x\(sender.pane.height)+\(sender.pane.x)+\(sender.pane.y)")
                try await WidgetDemo.fly(sender, laps: laps, speed: speed)
                sender.stop()
                print("sent \(sender.framesSent) frames, \(sender.framesShown) shown, \(sender.reconfigures) resize(s)")
                l.client.quit()
                try await Task.sleep(for: .milliseconds(300))
            } catch { failure = error }
            if let link { await Task.detached { link.close() }.value }
            if let failure { fail("widget: \(failure)") }
            exit(0)
        }
        dispatchMain()
    }
}
