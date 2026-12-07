import SwiftUI

/// The 180° in front of you, seen from the front: each window at its real angular size, the goggles' field of view
/// as a mint frame that follows the head (live) or the preview slider (off). Click a window to select it.
struct RoomStrip: View {
    @Bindable var model: RoomModel
    private let span = 180.0, rise = 50.0   // degrees across and up the strip

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let x = { (deg: Double) in (deg + span / 2) / span * w }
                let y = { (deg: Double) in (rise / 2 - deg) / rise * h }
                ZStack(alignment: .topLeading) {
                    ForEach([-90.0, -60, -30, 0, 30, 60, 90], id: \.self) { t in
                        Rectangle().fill(Palette.raised).frame(width: 1, height: h).offset(x: x(t))
                        Text(Self.degrees(t)).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondary)
                            .fixedSize().position(x: min(max(x(t), 14), w - 14), y: h - 10)
                    }
                    let fovLeft = x(model.yaw - model.fov / 2), fovWidth = model.fov / span * w
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Palette.mint.opacity(0.08))
                        .strokeBorder(Palette.mint, lineWidth: 2)
                        .frame(width: fovWidth, height: h * 0.84)
                        .offset(x: fovLeft, y: y(model.pitch) - h * 0.42)
                    Text("IN THE GOGGLES")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(0.6)
                        .foregroundStyle(Palette.mint).fixedSize()
                        .position(x: fovLeft + fovWidth / 2, y: max(y(model.pitch) - h * 0.42 - 10, 8))
                    ForEach(Array(zip(model.placed, model.layout.slots).enumerated()), id: \.element.0.id) { _, pair in
                        let (entry, slot) = pair
                        let wd = Double(slot.width) / model.pixelsPerDegree, hd = Double(slot.height) / model.pixelsPerDegree
                        slotView(entry, inView: abs(slot.yaw - model.yaw) < model.fov / 2 + wd / 2)
                            .frame(width: wd / span * w, height: hd / rise * h)
                            .offset(x: x(slot.yaw - wd / 2), y: y(hd / 2))
                    }
                    if model.placed.isEmpty {
                        Text("No windows yet. Tick one on the left.")
                            .font(.system(size: 15)).foregroundStyle(Palette.secondary)
                            .frame(width: w, height: h)
                    }
                }
                .frame(width: w, height: h, alignment: .topLeading)
            }
            .aspectRatio(span / rise, contentMode: .fit)
            .background(Palette.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))

            if !model.isLive {
                HStack(spacing: 14) {
                    Text("Preview a head turn").font(.system(size: 15, weight: .semibold))
                    Slider(value: $model.yaw, in: -70...70, step: 1).tint(Palette.mint)
                    Text(model.yaw == 0 ? "straight ahead" : Self.degrees(model.yaw) + (model.yaw > 0 ? " right" : " left"))
                        .font(.system(size: 14)).monospacedDigit().foregroundStyle(Palette.secondary)
                        .frame(width: 110, alignment: .trailing)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private func slotView(_ entry: RoomEntry, inView: Bool) -> some View {
        let selected = model.selected == entry.id
        let focused = model.isLive && entry.windowID != nil && entry.windowID == model.gazeFocused
        return Button { model.selected = entry.id } label: {
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    AppIcon(pid: model.pid(of: entry), size: 18)
                    Text(entry.app).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if focused {
                    Text("FOCUSED").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(0.6)
                        .foregroundStyle(Palette.mint)
                }
                Text("\(model.angle(of: entry.id)) · \(entry.size.label)")
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.secondary).lineLimit(1)
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(inView ? Palette.raised : Palette.card)
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(selected || focused ? Palette.mint : inView ? Palette.secondary : Palette.separator,
                              lineWidth: focused ? 3 : 2))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.app), \(model.angle(of: entry.id))")
    }

    static func degrees(_ v: Double) -> String {
        let r = Int(v.rounded())
        return (r > 0 ? "+" : r < 0 ? "−" : "") + "\(abs(r))°"
    }
}
