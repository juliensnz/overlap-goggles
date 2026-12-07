import GoggleOSD
import SwiftUI

/// The goggles' 1920 × 1080 panel, scaled to fit: a stand-in for the live feed, DJI's OSD areas, the centre kept
/// clear, the other seven spots as dashed slots to click, and the real widget (the goggles' own pixels) where it sits.
struct WidgetPreview: View {
    @Bindable var model: WidgetModel
    private let panel = CGSize(width: BridgeProtocol.panelWidth, height: BridgeProtocol.panelHeight)

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / panel.width
            ZStack(alignment: .topLeading) {
                scenery(s)
                Text("KEPT CLEAR")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 640 * s, height: 360 * s)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .offset(x: 640 * s, y: 360 * s)
                    .allowsHitTesting(false)
                if model.showZones {
                    ForEach(DJIOSDZone.example, id: \.name) { z in
                        Text("DJI OSD")
                            .font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.white)
                            .padding(3)
                            .frame(width: CGFloat(z.width) * s, height: CGFloat(z.height) * s, alignment: .topLeading)
                            .background(Color.orange.opacity(0.25))
                            .overlay(Rectangle().strokeBorder(Color.orange.opacity(0.9), lineWidth: 1))
                            .offset(x: CGFloat(z.x) * s, y: CGFloat(z.y) * s)
                            .allowsHitTesting(false)
                    }
                }
                ForEach(WidgetAnchor.allCases.filter { $0 != model.settings.placement.anchor }) { anchor in
                    let p = model.pane(at: anchor)
                    Button { model.settings.placement.anchor = anchor } label: {
                        Text(anchor.label.uppercased())
                            .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1)
                            .foregroundStyle(.white)
                            .frame(width: CGFloat(p.width) * s, height: CGFloat(p.height) * s)
                            .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Move the widget: \(anchor.label)")
                    .offset(x: CGFloat(p.x) * s, y: CGFloat(p.y) * s)
                }
                widget(s)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .aspectRatio(panel.width / panel.height, contentMode: .fit)
    }

    private func widget(_ s: CGFloat) -> some View {
        let p = model.previewPane
        return TimelineView(.animation(minimumInterval: 1 / 30, paused: model.preview != .pb)) { context in
            let look = model.previewLook(at: context.date.timeIntervalSinceReferenceDate)
            if let cg = LapWidgetRenderer.render(look).cgImage() {
                Image(decorative: cg, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: CGFloat(p.width) * s, height: CGFloat(p.height) * s)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.mint.opacity(0.9), lineWidth: 2))
            }
        }
        .offset(x: CGFloat(p.x) * s, y: CGFloat(p.y) * s)
        .allowsHitTesting(false)
    }

    /// Sky, field, a gate and the lens vignette: enough to judge contrast, not a picture.
    private func scenery(_ s: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(stops: [
                .init(color: Color(red: 0.42, green: 0.53, blue: 0.63), location: 0),
                .init(color: Color(red: 0.66, green: 0.72, blue: 0.76), location: 0.5),
                .init(color: Color(red: 0.37, green: 0.43, blue: 0.27), location: 0.51),
                .init(color: Color(red: 0.22, green: 0.28, blue: 0.16), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                .strokeBorder(Color(red: 1, green: 0.48, blue: 0.1), lineWidth: 26 * s)
                .frame(width: 420 * s, height: 300 * s)
                .mask(Rectangle().frame(width: 420 * s, height: 300 * s - 26 * s).frame(maxHeight: .infinity, alignment: .top))
                .offset(x: 750 * s, y: 400 * s)
            RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: 500 * s, endRadius: 1150 * s)
        }
        .frame(width: panel.width * s, height: panel.height * s)
        .allowsHitTesting(false)
    }
}
