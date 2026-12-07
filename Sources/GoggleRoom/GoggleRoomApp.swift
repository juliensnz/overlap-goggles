import AppKit
import SwiftUI

/// Goggle Room: pick the Mac windows shown around you in the DJI Goggles 3 (the `goggle-osd room` engine, live).
@main
struct GoggleRoomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = RoomModel()
    @State private var widget = WidgetModel()

    var body: some Scene {
        Window("Goggle Room", id: "manager") {
            ManagerView(model: model, widget: widget)
                .frame(minWidth: 980, minHeight: 620)
                .preferredColorScheme(.dark)
                .task {
                    while !Task.isCancelled {
                        await model.refreshWindows()
                        model.refreshAccessibility()
                        try? await Task.sleep(for: .seconds(3))
                    }
                }
        }
        .defaultSize(width: 1320, height: 820)

        MenuBarExtra {
            MenuView(model: model)
                .preferredColorScheme(.dark)
        } label: {
            Image(systemName: model.isLive ? "visionpro.fill" : "visionpro")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run from `swift run` (no bundle) it would start as a background process without a Dock icon or focus.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    /// The menu bar item keeps the room running with the window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

enum Palette {
    static let mint = Color(red: 0x71 / 255, green: 0xF3 / 255, blue: 0xC1 / 255)
    static let success = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    static let danger = Color(red: 1, green: 0x42 / 255, blue: 0x45 / 255)
    static let card = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    static let raised = Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
    static let separator = Color(red: 0x38 / 255, green: 0x38 / 255, blue: 0x3B / 255)
    static let fill = Color(red: 118 / 255, green: 118 / 255, blue: 128 / 255).opacity(0.24)
    static let secondary = Color(red: 235 / 255, green: 235 / 255, blue: 245 / 255).opacity(0.6)
}

/// THIS WEEK-style kicker.
struct MonoLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .tracking(1.6)
            .foregroundStyle(Palette.secondary)
    }
}

struct LiveTag: View {
    var body: some View {
        Text("LIVE")
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .tracking(0.6)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Palette.mint, in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(.black)
    }
}

/// The app's icon for a window, from its process.
struct AppIcon: View {
    let pid: pid_t
    var size: CGFloat = 28
    var body: some View {
        if let icon = NSRunningApplication(processIdentifier: pid)?.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Palette.raised).frame(width: size, height: size)
        }
    }
}

extension RoomModel {
    var statusLine: String {
        switch phase {
        case .off: return "Goggles 3 · USB"
        case .starting(let step): return step
        case .live:
            guard let s = stats else { return "Goggles 3 · USB · starting the stream" }
            return "Goggles 3 · USB · " + String(format: "%.0f fps", s.shownPerSecond)
                + (s.drawnToShownMsP50.map { String(format: " · %.0f ms", $0) } ?? "")
        case .failed: return "Not connected"
        }
    }

    var statusColor: Color {
        switch phase {
        case .live: return Palette.success
        case .starting: return .orange
        case .failed: return Palette.danger
        case .off: return Palette.secondary
        }
    }

    func pid(of entry: RoomEntry) -> pid_t { windows.first { $0.id == entry.windowID }?.pid ?? 0 }
}
