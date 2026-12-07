import GoggleOSD
import SwiftUI

/// The manager window, two tabs. Room: open windows on the left, the room in the middle, the selected window and
/// room settings on the right. Lap widget: where the lap widget sits in the goggles and what it shows.
struct ManagerView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case room = "Room", widget = "Lap widget"
        var id: Self { self }
    }

    @Bindable var model: RoomModel
    @Bindable var widget: WidgetModel
    @State private var search = ""
    @State private var tab = Tab.room

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Palette.separator)
            switch tab {
            case .room:
                HStack(spacing: 0) {
                    sidebar.frame(width: 300)
                    Divider().overlay(Palette.separator)
                    center.frame(maxWidth: .infinity)
                    Divider().overlay(Palette.separator)
                    inspector.frame(width: 300)
                }
            case .widget:
                LapWidgetView(model: widget, roomBusy: model.isLive || model.isBusy)
            }
        }
        .background(.black)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("Goggle Room").font(.system(size: 17, weight: .semibold))
            Picker("Tab", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 200)
            HStack(spacing: 6) {
                Circle().fill(model.statusColor).frame(width: 8, height: 8)
                Text(model.statusLine).lineLimit(1)
            }
            .font(.system(size: 13))
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Palette.fill, in: Capsule())
            if model.isLive { LiveTag() }
            Spacer()
            if tab == .room { roomButtons }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Palette.card)
    }

    @ViewBuilder private var roomButtons: some View {
        Button { model.recenter() } label: { Label("Recenter", systemImage: "scope") }
            .buttonStyle(PillStyle(primary: false, fill: false))
            .disabled(!model.isLive)
        Button {
            Task { model.isLive ? await model.stop() : await model.start() }
        } label: {
            Label(model.isLive ? "Stop room" : "Start room", systemImage: model.isLive ? "stop.fill" : "play.fill")
        }
        .buttonStyle(PillStyle(primary: true))
        .disabled(model.isBusy || (!model.isLive && (model.placed.isEmpty || widget.isLive || widget.isBusy)))
    }

    // MARK: Sidebar

    private var shownWindows: [RoomWindow] {
        search.isEmpty ? model.windows : model.windows.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search windows", text: $search)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12).frame(height: 34)
                .background(Palette.fill, in: RoundedRectangle(cornerRadius: 10))
            MonoLabel("Open windows")
            if let problem = model.permissionProblem {
                Text(problem).font(.system(size: 13)).foregroundStyle(Palette.secondary)
                Button("Open Privacy settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shownWindows, id: \.id) { w in
                        windowRow(w)
                        if w.id != shownWindows.last?.id { Divider().overlay(Palette.separator) }
                    }
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                if !model.missing.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        MonoLabel("Not on screen")
                        ForEach(model.missing) { e in
                            HStack {
                                Text(e.name).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1)
                                Spacer()
                                Button { model.remove(e.id) } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.plain).foregroundStyle(Palette.secondary)
                                    .accessibilityLabel("Forget \(e.name)")
                            }
                        }
                    }
                    .padding(.top, 16)
                }
            }
            Text("Tick a window to put it in the room. New windows join on the right.")
                .font(.system(size: 13)).foregroundStyle(Palette.secondary)
        }
        .padding(16)
    }

    private func windowRow(_ w: RoomWindow) -> some View {
        let entry = model.entry(for: w)
        return Toggle(isOn: Binding(get: { entry != nil }, set: { _ in model.toggle(w) })) {
            HStack(spacing: 10) {
                AppIcon(pid: w.pid)
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.app).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(w.title.isEmpty ? "Untitled" : w.title).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let entry {
                    Text(model.angle(of: entry.id)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Palette.mint)
                }
            }
        }
        .toggleStyle(.checkbox)
        .tint(Palette.mint)
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    // MARK: Center

    private var center: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    MonoLabel("The room around you")
                    Text(roomTitle).font(.system(size: 22, weight: .bold))
                }
                Spacer()
                if !model.placed.isEmpty {
                    Text("Spans \(Int(span.rounded()))° of the 180° in front of you")
                        .font(.system(size: 14)).foregroundStyle(Palette.secondary).monospacedDigit()
                }
            }
            RoomStrip(model: model)
            if model.isLive, let s = model.stats {
                HStack(spacing: 12) {
                    StatTile(label: "Frame rate", value: String(format: "%.0f fps", s.shownPerSecond))
                    StatTile(label: "Drawn → shown", value: s.drawnToShownMsP50.map { String(format: "%.0f ms", $0) } ?? "–")
                    StatTile(label: "Head poses", value: String(format: "%.0f / s", model.posesPerSecond))
                    StatTile(label: "Stream", value: String(format: "%.1f Mbit/s", s.mbps))
                }
            } else if case .failed(let problem) = model.phase {
                Text(problem).font(.system(size: 14)).foregroundStyle(Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                    .textSelection(.enabled)
            } else if !model.isLive {
                Text("The room is off. Start it to send this view to the goggles. You can change windows while it runs: nothing restarts.")
                    .font(.system(size: 15)).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
            }
            Spacer()
        }
        .padding(20)
    }

    private var span: Double {
        let l = model.layout
        guard let first = l.slots.first, let last = l.slots.last else { return 0 }
        return (last.yaw + Double(last.width) / 2 / l.pixelsPerDegree) - (first.yaw - Double(first.width) / 2 / l.pixelsPerDegree)
    }

    private var roomTitle: String {
        let n = model.placed.count
        guard n > 0 else { return "Empty room" }
        let inView = model.layout.slots.filter {
            abs($0.yaw - model.yaw) < model.fov / 2 + Double($0.width) / 2 / model.pixelsPerDegree
        }.count
        return "\(n) \(n == 1 ? "window" : "windows") · \(inView) in view"
    }

    // MARK: Inspector

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let id = model.selected, let e = model.room.first(where: { $0.id == id }) {
                    MonoLabel("Selected window")
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.app).font(.system(size: 17, weight: .semibold))
                            Text([e.title, model.angle(of: e.id)].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(2)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Size").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary)
                            Picker("Size", selection: Binding(get: { e.size }, set: { model.setSize($0, for: e.id) })) {
                                ForEach(RoomSize.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden()
                            let p = e.size.pixels
                            Text("\(p.width) × \(p.height) px · \(Int((Double(p.width) / model.pixelsPerDegree).rounded()))° × \(Int((Double(p.height) / model.pixelsPerDegree).rounded()))° of the room")
                                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        }
                        HStack(spacing: 8) {
                            Button("Move left") { model.move(e.id, by: -1) }.buttonStyle(PillStyle(primary: false))
                            Button("Move right") { model.move(e.id, by: 1) }.buttonStyle(PillStyle(primary: false))
                        }
                        Button("Remove from the room") { model.remove(e.id) }
                            .buttonStyle(.plain).foregroundStyle(Palette.danger).font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .padding(16).background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                }
                MonoLabel("Focus")
                VStack(spacing: 0) {
                    SettingRow(label: "Focus the window you look at") {
                        Toggle("", isOn: $model.focusFollowsGaze).toggleStyle(.switch).labelsHidden().tint(Palette.success)
                    }
                    Divider().overlay(Palette.separator)
                    SettingRow(label: "Bring the pointer along") {
                        Toggle("", isOn: $model.pointerFollows).toggleStyle(.switch).labelsHidden().tint(Palette.success)
                            .disabled(!model.focusFollowsGaze)
                    }
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                if model.focusFollowsGaze && !model.accessibilityTrusted {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Allow Accessibility to raise the exact window you look at. Without it, its app comes forward with its own front window.")
                            .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                        HStack(spacing: 8) {
                            Button("Allow…") { WindowFocuser.askForPermission() }.buttonStyle(PillStyle(primary: false))
                            Button("Settings") { WindowFocuser.openAccessibilitySettings() }.buttonStyle(PillStyle(primary: false))
                        }
                    }
                } else if model.focusFollowsGaze {
                    Text("Rest your eyes on a window for a moment: it gets the keyboard\(model.pointerFollows ? " and the pointer" : "") and a mint outline in the goggles.")
                        .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                }
                MonoLabel("Room")
                VStack(spacing: 0) {
                    SettingRow(label: "Gap between windows") {
                        Stepper(value: $model.gap, in: 0...15, step: 1) {
                            Text("\(Int(model.gap))°").monospacedDigit()
                        }
                    }
                    Divider().overlay(Palette.separator)
                    SettingRow(label: "Prediction") { Text("40 ms").foregroundStyle(Palette.secondary) }
                    Divider().overlay(Palette.separator)
                    SettingRow(label: "Bitrate") { Text("20 Mbit/s").foregroundStyle(Palette.secondary) }
                    Divider().overlay(Palette.separator)
                    SettingRow(label: "Frame rate") { Text("60 fps").foregroundStyle(Palette.secondary) }
                    Divider().overlay(Palette.separator)
                    SettingRow(label: "Link") { Text("USB").foregroundStyle(Palette.secondary) }
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
                Text("60 fps is the most the goggles decode at full size. OK on the goggles recenters the room.")
                    .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                if !model.log.isEmpty {
                    DisclosureGroup("Log") {
                        Text(model.log.suffix(40).joined(separator: "\n"))
                            .font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.secondary)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 13))
                }
            }
            .padding(16)
        }
    }
}

struct SettingRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    var body: some View {
        HStack { Text(label); Spacer(); content }
            .font(.system(size: 15)).monospacedDigit()
            .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

struct StatTile: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MonoLabel(label)
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
    }
}

/// Full-width capsule: white with black text for the main action, quiet fill for the others.
struct PillStyle: ButtonStyle {
    let primary: Bool
    /// Secondary pills share their row's width (Move left | Move right); off in the toolbar.
    var fill = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 16).frame(height: 34)
            .frame(maxWidth: primary || !fill ? nil : .infinity)
            .background(primary ? AnyShapeStyle(Color.white) : AnyShapeStyle(Palette.fill), in: Capsule())
            .foregroundStyle(primary ? .black : .white)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(Capsule())
    }
}
