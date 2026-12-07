import GoggleOSD
import SwiftUI

/// Goggle Room › Lap widget: where the lap widget sits in the goggles and what it shows. The preview on the left,
/// the settings on the right (design: "Goggle Lap Widget" canvas, Mac settings).
struct LapWidgetView: View {
    @Bindable var model: WidgetModel
    /// The room holds the bridge while it runs: no widget test then.
    let roomBusy: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView { preview.padding(20) }
                .frame(maxWidth: .infinity)
            Divider().overlay(Palette.separator)
            ScrollView { inspector.padding(16) }
                .frame(width: 330)
        }
    }

    // MARK: Preview

    private var preview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lap widget").font(.system(size: 22, weight: .bold))
                    Text(model.isLive ? "Click a spot to move the widget. The goggles follow at once."
                                      : "Click a spot to move the widget.")
                        .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                Picker("Preview", selection: $model.preview) {
                    ForEach(WidgetModel.Preview.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            }
            WidgetPreview(model: model)
            overlapNote
            let p = model.previewPane
            Text("Pane \(p.width) × \(p.height) at x \(p.x), y \(p.y) · card \(model.settings.placement.margin + WidgetPane.margin) px from the edge")
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.secondary)
            if case .failed(let problem) = model.phase {
                Text(problem).font(.system(size: 13)).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
                    .textSelection(.enabled)
            }
        }
    }

    private var overlapNote: some View {
        let hits = model.djiOverlap
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: hits.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(hits.isEmpty ? Palette.secondary : .orange)
            Text(hits.isEmpty
                 ? "Clear of the goggles’ own OSD. The orange areas are an example layout: check yours in the goggles."
                 : "DJI’s own OSD draws at the \(hits.map(\.name).joined(separator: " and ")), above the widget. Raise the margin or pick another spot.")
                .font(.system(size: 13)).foregroundStyle(Color(white: 0.82))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(hits.isEmpty ? AnyShapeStyle(Palette.card) : AnyShapeStyle(Color.orange.opacity(0.14)),
                    in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Inspector

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            MonoLabel("Position")
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    AnchorGrid(anchor: $model.settings.placement.anchor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.settings.placement.anchor.label).font(.system(size: 17, weight: .semibold))
                        Text("The centre stays clear for flying.").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                }
                Divider().overlay(Palette.separator)
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Edge margin").font(.system(size: 14, weight: .semibold))
                        Text("From the panel edge to the pane").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Stepper(value: $model.settings.placement.margin, in: WidgetPlacement.marginRange, step: 8) {
                        Text("\(model.settings.placement.margin) px").monospacedDigit().font(.system(size: 14, weight: .semibold))
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))

            MonoLabel("Layout")
            VStack(alignment: .leading, spacing: 8) {
                Picker("Layout", selection: $model.settings.layout) {
                    ForEach(WidgetLayout.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(layoutNote).font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))

            MonoLabel("Show")
            VStack(spacing: 0) {
                switchRow("Best lap chip", "Session best, once two laps are in", $model.settings.showBestChip,
                          enabled: model.settings.layout != .compact)
                Divider().overlay(Palette.separator)
                switchRow("Ghost bar", "The lap against the best and the PB", $model.settings.showGhostBar)
                Divider().overlay(Palette.separator)
                switchRow("Laps left on the pack", "Extended only", $model.settings.showPack,
                          enabled: model.settings.layout == .extended)
                Divider().overlay(Palette.separator)
                switchRow("Calm mode", "No pop, shine or mint card on a PB", $model.settings.calm)
                Divider().overlay(Palette.separator)
                switchRow("Show DJI OSD areas", "In this preview only", $model.showZones)
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))

            MonoLabel("Look")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Card opacity").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("\(Int((model.settings.cardOpacity * 100).rounded())) %").monospacedDigit().foregroundStyle(Palette.secondary)
                }
                Slider(value: $model.settings.cardOpacity, in: WidgetSettings.opacityRange, step: 0.05)
                    .tint(Palette.mint)
                    .accessibilityLabel("Card opacity")
                Text("Darker reads better over a bright sky; lighter shows more of the gate.")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))

            testRow.padding(.top, 4)
        }
    }

    private var layoutNote: String {
        switch model.settings.layout {
        case .compact: return "One line, 400 × 80. Lap, clock, delta."
        case .standard: return "640 × 176. Adds the last lap, the best and the ghost bar."
        case .extended: return "640 × 240. Adds average, best 3, spread, vs PB, pack."
        }
    }

    private var testRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(statusLine).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(2)
            }
            HStack {
                Text("DJI’s screen").font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("DJI’s screen", selection: $model.gogglesUI) {
                    ForEach(WidgetModel.GogglesUI.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                .disabled(model.isLive || model.isBusy)
            }
            Text("Shown to fly: the feed, the widget, then DJI’s OSD on top. Without the air unit DJI’s screen is solid black and hides the widget: use Hidden or Half on the bench.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(model.isLive ? "Stop the test" : "Test in the goggles") {
                    Task { model.isLive ? await model.stopTest() : await model.startTest() }
                }
                .buttonStyle(PillStyle(primary: !model.isLive))
                .disabled(model.isBusy || (roomBusy && !model.isLive))
                Button("Reset") { model.reset() }
                    .buttonStyle(.plain).foregroundStyle(Palette.mint).font(.system(size: 14, weight: .semibold))
            }
            Text(roomBusy ? "Stop the room first: it holds the goggles." : "Flies the sample race over and over; lap 4 beats the PB.")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
        }
    }

    private var statusLine: String {
        switch model.phase {
        case .off: return "Not testing"
        case .starting(let step): return step
        case .live: return "Testing in the goggles · sample race"
        case .failed: return "Not connected"
        }
    }

    private var statusColor: Color {
        switch model.phase {
        case .live: return Palette.success
        case .starting: return .orange
        case .failed: return Palette.danger
        case .off: return Palette.secondary
        }
    }

    private func switchRow(_ label: String, _ note: String, _ value: Binding<Bool>, enabled: Bool = true) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.system(size: 14, weight: .semibold))
                Text(note).font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            Toggle(label, isOn: value).toggleStyle(.switch).labelsHidden().tint(Palette.success)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// The 3 × 3 position picker: eight spots, each cell marked toward its corner or edge; the centre is disabled.
struct AnchorGrid: View {
    @Binding var anchor: WidgetAnchor

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(0..<3) { column in cell(WidgetAnchor.at(column: column, row: row), column: column, row: row) }
                }
            }
        }
        .frame(width: 168)
    }

    @ViewBuilder
    private func cell(_ a: WidgetAnchor?, column: Int, row: Int) -> some View {
        let on = a == anchor
        let alignment = Alignment(horizontal: [.leading, .center, .trailing][column], vertical: [.top, .center, .bottom][row])
        Button { if let a { anchor = a } } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(on ? Palette.mint : a == nil ? .clear : Color(white: 0.55))
                .frame(width: 18, height: 7)
                .padding(6)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: alignment)
                .background(on ? Palette.mint.opacity(0.16) : a == nil ? .clear : Palette.raised, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(on ? Palette.mint : a == nil ? Palette.separator : .clear,
                                      style: StrokeStyle(lineWidth: 1.5, dash: a == nil ? [4, 3] : []))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(a == nil)
        .help(a?.label ?? "Centre: kept clear")
        .accessibilityLabel(a?.label ?? "Centre, kept clear")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
