import CoreGraphics
import Foundation

/// The extended layout's session strip and the summary card after the race.
extension LapWidgetRenderer {
    static func drawStrip(_ look: WidgetLook, _ c: WidgetCanvas) {
        guard !look.stats.isEmpty else { return }
        let top = m + 144 + 8
        c.fill(c.roundedRect(c.rect(m, top, 608, 56), radius: 16), WidgetCanvas.cardFill(mint: 0, opacity: look.cardOpacity))
        let column = (608 - 40) / CGFloat(look.stats.count)
        for (i, stat) in look.stats.enumerated() {
            let x = m + 20 + CGFloat(i) * column
            c.text(stat.key, x: x, baseline: top + 22, font: WidgetCanvas.mono(12), color: WidgetCanvas.color(.dim))
            c.text(stat.value, x: x, baseline: top + 46, font: WidgetCanvas.sans(21), color: WidgetCanvas.color(stat.ink))
        }
    }

    static func drawSummary(_ look: WidgetLook, _ c: WidgetCanvas) {
        guard let s = look.summary else { return }
        let x = m + 26
        c.fill(c.roundedRect(c.rect(m, m, 608, 304), radius: 24), WidgetCanvas.cardFill(mint: 0, opacity: min(look.cardOpacity + 7, 92)))
        let kicker = c.text(s.kicker, x: x, baseline: m + 40, font: WidgetCanvas.mono(18), color: WidgetCanvas.color(.dim))
        if s.newPB {
            let font = WidgetCanvas.mono(15), left = x + kicker + 10
            let w = c.width("NEW PB", font: font) + 18
            c.fill(c.roundedRect(c.rect(left, m + 22, w, 24), radius: 6), WidgetCanvas.color(.mint))
            c.text("NEW PB", x: left + 9, baseline: m + 40, font: font, color: WidgetCanvas.color(.ink), halo: false)
        }
        c.text("BEST LAP", x: x, baseline: m + 82, font: WidgetCanvas.mono(13), color: WidgetCanvas.color(.dim))
        c.text(s.best, x: x - 2, baseline: m + 150, font: WidgetCanvas.sans(76), color: WidgetCanvas.color(.mint))
        if !s.versus.isEmpty {
            c.text(s.versus, x: x, baseline: m + 180, font: WidgetCanvas.sans(20), color: WidgetCanvas.color(s.versusInk))
        }
        for (i, stat) in s.stats.enumerated() {
            let sx = m + 352 + CGFloat(i % 2) * 130, sy = m + 82 + CGFloat(i / 2) * 58
            c.text(stat.key, x: sx, baseline: sy, font: WidgetCanvas.mono(12), color: WidgetCanvas.color(.dim))
            c.text(stat.value, x: sx, baseline: sy + 28, font: WidgetCanvas.sans(24), color: WidgetCanvas.color(stat.ink))
        }
        // Every lap as a bar, slower is taller, the best in mint.
        guard !s.bars.isEmpty else { return }
        let gap: CGFloat = 10, area = CGFloat(556), bottom = m + 262
        let w = (area - gap * CGFloat(s.bars.count - 1)) / CGFloat(s.bars.count)
        let labelFont = WidgetCanvas.mono(w < 60 ? 10 : 13)
        for (i, bar) in s.bars.enumerated() {
            let bx = x + CGFloat(i) * (w + gap), h = 52 * CGFloat(bar.height) / 1000
            c.fill(c.roundedRect(c.rect(bx, bottom - h, w, h), radius: 4),
                   bar.best ? WidgetCanvas.color(.mint) : WidgetCanvas.rgb(255, 255, 255, 0.5))
            let lw = c.width(bar.label, font: labelFont)
            c.text(bar.label, x: bx + (w - lw) / 2, baseline: bottom + 18, font: labelFont,
                   color: WidgetCanvas.color(bar.best ? .mint : .dim))
        }
    }
}
