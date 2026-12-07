import CoreGraphics
import CoreText
import Foundation

/// Draws a `WidgetLook` into a transparent pane (straight-alpha BGRA): the card, and its 16 px clear margin for the
/// pop and the glow. The design is the "Goggle Lap Widget" canvas; sizes are panel pixels.
public enum LapWidgetRenderer {
    public static func paneSize(_ mode: WidgetLook.Mode) -> (width: Int, height: Int) {
        switch mode {
        case .compact: return WidgetPane.compact
        case .standard: return WidgetPane.standard
        case .extended: return WidgetPane.extended
        case .summary: return WidgetPane.summary
        }
    }

    public static func render(_ look: WidgetLook) -> BGRAImage {
        let (width, height) = paneSize(look.mode)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: BGRAImage.bitmapInfo.rawValue)!
            let canvas = WidgetCanvas(ctx: ctx, height: CGFloat(height))
            switch look.mode {
            case .compact: drawCompact(look, canvas)
            case .standard: drawCard(look, canvas)
            case .extended: drawCard(look, canvas); drawStrip(look, canvas)
            case .summary: drawSummary(look, canvas)
            }
        }
        return BGRAImage.fromPremultiplied(width: width, height: height, bytes)
    }

    // MARK: Card (standard and extended)

    static let m = CGFloat(WidgetPane.margin)

    private static func drawCard(_ look: WidgetLook, _ c: WidgetCanvas) {
        let card = c.rect(m, m, 608, 144)
        let ctx = c.ctx
        ctx.saveGState()
        scale(ctx, around: card, look.scale)
        let path = c.roundedRect(card, radius: 22)
        background(look, path: path, card: card, c)

        let onMint = look.onMint
        let dim = WidgetCanvas.color(onMint ? .ink : .dim)
        let x = m + 26
        let kickerFont = WidgetCanvas.mono(18)
        var tagX = x + c.text(look.kicker, x: x, baseline: m + 38, font: kickerFont, color: dim, halo: !onMint) + 10
        if let badge = look.badge {
            tagX += tag(badge, x: tagX, top: m + 20, font: WidgetCanvas.mono(15),
                        fill: WidgetCanvas.color(onMint ? .ink : .mint), text: WidgetCanvas.color(onMint ? .mint : .ink),
                        progress: look.badgeIn, c) + 10
        }
        if let chip = look.chip {
            tag(chip, x: tagX, top: m + 20, font: WidgetCanvas.mono(15), fill: WidgetCanvas.rgb(113, 243, 193, 0.18),
                text: WidgetCanvas.color(.mint), progress: 100, c)
        }
        c.text(look.line2, x: x, baseline: m + 74, font: WidgetCanvas.sans(23),
               color: WidgetCanvas.color(onMint ? .inkSoft : .dim), halo: !onMint)
        if let delta = look.delta {
            c.text(delta, x: x, baseline: m + 110, font: WidgetCanvas.sans(30), color: WidgetCanvas.color(look.deltaInk), halo: !onMint)
        }
        c.text(look.main, x: m + 582, baseline: m + 100, font: WidgetCanvas.sans(88),
               color: WidgetCanvas.color(look.mainInk), align: .right, halo: !onMint)
        if let bar = look.bar { drawBar(bar, x: m + 26, top: m + 122, width: 556, height: 8, onMint: onMint, c) }
        ctx.restoreGState()
    }

    private static func drawCompact(_ look: WidgetLook, _ c: WidgetCanvas) {
        let card = c.rect(m, m, 368, 48)
        let ctx = c.ctx
        ctx.saveGState()
        scale(ctx, around: card, look.scale)
        let path = c.roundedRect(card, radius: 14)
        background(look, path: path, card: card, c)
        let onMint = look.onMint
        var x = m + 18
        x += c.text(look.kicker, x: x, baseline: m + 30, font: WidgetCanvas.mono(17),
                    color: WidgetCanvas.color(onMint ? .ink : .dim), halo: !onMint) + 14
        c.text(look.main, x: x, baseline: m + 37, font: WidgetCanvas.sans(36), color: WidgetCanvas.color(look.mainInk), halo: !onMint)
        if let delta = look.delta {
            c.text(delta, x: m + 350, baseline: m + 33, font: WidgetCanvas.sans(22), color: WidgetCanvas.color(look.deltaInk),
                   align: .right, halo: !onMint)
        }
        if let bar = look.bar {
            ctx.addPath(path)
            ctx.clip()
            drawBar(bar, x: m, top: m + 44, width: 368, height: 4, onMint: onMint, ticks: false, c)
        }
        ctx.restoreGState()
    }

    // MARK: Parts

    /// The pop: scales the card about its centre.
    private static func scale(_ ctx: CGContext, around r: CGRect, _ perMille: Int) {
        guard perMille != 1000 else { return }
        let s = CGFloat(perMille) / 1000
        ctx.translateBy(x: r.midX, y: r.midY)
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -r.midX, y: -r.midY)
    }

    /// Card fill (with the glow), the session-best ring and the PB shine.
    private static func background(_ look: WidgetLook, path: CGPath, card: CGRect, _ c: WidgetCanvas) {
        let ctx = c.ctx
        ctx.saveGState()
        if look.glow > 0 {
            ctx.setShadow(offset: .zero, blur: 14, color: WidgetCanvas.rgb(113, 243, 193, CGFloat(look.glow) / 100 * 0.8))
        }
        c.fill(path, WidgetCanvas.cardFill(mint: look.mint, opacity: look.cardOpacity))
        ctx.restoreGState()
        if look.ring > 0 {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: card.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 20.5, cornerHeight: 20.5, transform: nil))
            ctx.setStrokeColor(WidgetCanvas.rgb(113, 243, 193, CGFloat(look.ring) / 100))
            ctx.setLineWidth(3)
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let shine = look.shine {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let left = card.minX + card.width * CGFloat(shine) / 100, w: CGFloat = 96, skew = card.height * 0.32
            let band = CGMutablePath()
            band.move(to: CGPoint(x: left + skew, y: card.maxY))
            band.addLine(to: CGPoint(x: left + skew + w, y: card.maxY))
            band.addLine(to: CGPoint(x: left + w, y: card.minY))
            band.addLine(to: CGPoint(x: left, y: card.minY))
            band.closeSubpath()
            ctx.addPath(band)
            ctx.clip()
            let clear = WidgetCanvas.rgb(255, 255, 255, 0), white = WidgetCanvas.rgb(255, 255, 255, 0.65)
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [clear, white, clear] as CFArray,
                                      locations: [0, 0.5, 1])!
            ctx.drawLinearGradient(gradient, start: CGPoint(x: left, y: card.midY), end: CGPoint(x: left + w + skew, y: card.midY), options: [])
            ctx.restoreGState()
        }
    }

    /// A small rounded tag. Returns its width.
    @discardableResult
    private static func tag(_ text: String, x: CGFloat, top: CGFloat, font: CTFont, fill: CGColor, text color: CGColor,
                            progress: Int, _ c: WidgetCanvas) -> CGFloat {
        let w = c.width(text, font: font) + 18
        let p = CGFloat(progress) / 100
        c.ctx.saveGState()
        c.ctx.setAlpha(p)
        let dy = -8 * (1 - p)
        c.fill(c.roundedRect(c.rect(x, top + dy, w, 24), radius: 6), fill)
        c.text(text, x: x + 9, baseline: top + dy + 18, font: font, color: color, halo: false)
        c.ctx.restoreGState()
        return w
    }

    /// The ghost bar: the lap against the best (mint tick) and the track PB (white tick).
    static func drawBar(_ bar: WidgetLook.Bar, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat, onMint: Bool,
                        ticks: Bool = true, _ c: WidgetCanvas) {
        let radius = height / 2
        c.fill(c.roundedRect(c.rect(x, top, width, height), radius: radius),
               onMint ? WidgetCanvas.rgb(0, 0, 0, 0.22) : WidgetCanvas.rgb(255, 255, 255, 0.18))
        let fill = width * CGFloat(bar.fill) / 1000
        if fill > 0 { c.fill(c.roundedRect(c.rect(x, top, max(fill, height), height), radius: radius), WidgetCanvas.color(bar.fillInk)) }
        guard ticks else { return }
        for (tick, ink) in [(bar.pbTick, WidgetInk.white), (bar.bestTick, WidgetInk.mint)] {
            guard let tick else { continue }
            c.fill(c.roundedRect(c.rect(x + width * CGFloat(tick) / 1000 - 2, top - 5, 4, height + 10), radius: 2), WidgetCanvas.color(ink))
        }
    }
}
