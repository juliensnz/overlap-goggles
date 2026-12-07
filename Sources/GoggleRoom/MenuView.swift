import GoggleOSD
import SwiftUI

/// The menu bar popover: status, quick window toggles, Recenter, Start/Stop, and the way back to the manager.
struct MenuView: View {
    @Bindable var model: RoomModel
    @Environment(\.openWindow) private var openWindow

    private var others: [RoomWindow] { model.windows.filter { model.entry(for: $0) == nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Goggle Room").font(.system(size: 17, weight: .semibold))
                Spacer()
                if model.isLive { LiveTag() }
            }
            HStack(spacing: 6) {
                Circle().fill(model.statusColor).frame(width: 8, height: 8)
                Text(model.statusLine).lineLimit(1).monospacedDigit()
            }
            .font(.system(size: 13)).foregroundStyle(Palette.secondary)

            MonoLabel("In the room")
            group(model.placed.compactMap { e in model.windows.first { $0.id == e.windowID } }, inRoom: true)
            if !others.isEmpty {
                MonoLabel("Also open")
                group(Array(others.prefix(6)), inRoom: false)
            }
            HStack(spacing: 8) {
                Button("Recenter") { model.recenter() }.buttonStyle(PillStyle(primary: false)).disabled(!model.isLive)
                Button(model.isLive ? "Stop room" : "Start room") {
                    Task { model.isLive ? await model.stop() : await model.start() }
                }
                .buttonStyle(PillStyle(primary: true))
                .disabled(model.isBusy || (!model.isLive && model.placed.isEmpty))
            }
            HStack {
                Button("Open the manager") {
                    openWindow(id: "manager")
                    NSApp.activate()
                }
                .buttonStyle(.plain).foregroundStyle(Palette.mint).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Quit") { Task { await model.stop(); NSApp.terminate(nil) } }
                    .buttonStyle(.plain).foregroundStyle(Palette.secondary).font(.system(size: 14))
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func group(_ windows: [RoomWindow], inRoom: Bool) -> some View {
        VStack(spacing: 0) {
            if windows.isEmpty {
                Text("None yet").font(.system(size: 13)).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
            }
            ForEach(windows, id: \.id) { w in
                Toggle(isOn: Binding(get: { inRoom }, set: { _ in model.toggle(w) })) {
                    HStack {
                        Text(w.title.isEmpty ? w.app : "\(w.app) · \(w.title)")
                            .font(.system(size: 14, weight: inRoom ? .semibold : .regular)).lineLimit(1)
                        Spacer()
                        if let e = model.entry(for: w) {
                            Text(model.angle(of: e.id)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(Palette.mint)
                        }
                    }
                }
                .toggleStyle(.checkbox)
                .padding(.horizontal, 12).padding(.vertical, 8)
                if w.id != windows.last?.id { Divider().overlay(Palette.separator) }
            }
        }
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }
}
