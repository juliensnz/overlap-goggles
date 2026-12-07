import CoreGraphics
import CoreText
import Foundation

/// A Core Graphics context with top-left coordinates for the widget's drawing (Core Graphics is y-up), and the
/// widget's fonts and colours. Core Graphics + Core Text only, so it runs on the Mac and the phone alike.
struct WidgetCanvas {
    let ctx: CGContext
    let height: CGFloat

    /// A rectangle given from the top-left.
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: height - y - h, width: w, height: h)
    }

    func roundedRect(_ r: CGRect, radius: CGFloat) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func fill(_ path: CGPath, _ color: CGColor) {
        ctx.addPath(path)
        ctx.setFillColor(color)
        ctx.fillPath()
    }

    /// Text with its baseline at `baseline` (from the top). Returns its advance width.
    @discardableResult
    func text(_ string: String, x: CGFloat, baseline: CGFloat, font: CTFont, color: CGColor,
              align: Alignment = .left, halo: Bool = true) -> CGFloat {
        let line = Self.line(string, font: font, color: color)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let left = align == .left ? x : x - width
        ctx.saveGState()
        // A soft dark halo keeps edges readable where the card is light-struck; none on the mint card.
        if halo { ctx.setShadow(offset: .zero, blur: 3, color: CGColor(gray: 0, alpha: 0.85)) }
        ctx.textPosition = CGPoint(x: left, y: height - baseline)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return width
    }

    func width(_ string: String, font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(Self.line(string, font: font, color: CGColor(gray: 1, alpha: 1)), nil, nil, nil))
    }

    enum Alignment { case left, right }

    static func line(_ string: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
    }

    // MARK: Fonts and colours

    /// SF Pro with tabular digits (numbers and words).
    static func sans(_ size: CGFloat) -> CTFont { LapOSDRenderer.font(size: size, bold: true) }

    /// Monospaced caps for kickers and tags, as the app's mono labels.
    static func mono(_ size: CGFloat) -> CTFont {
        CTFontCreateWithName("Menlo-Bold" as CFString, size, nil)
    }

    static func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: a)
    }

    static func color(_ ink: WidgetInk) -> CGColor {
        switch ink {
        case .white: return rgb(255, 255, 255)
        case .dim: return rgb(199, 201, 209)
        case .mint: return rgb(113, 243, 193)
        case .faster: return rgb(76, 255, 106)
        case .slower: return rgb(255, 77, 77)
        case .warning: return rgb(255, 146, 48)
        case .ink: return rgb(0, 0, 0)
        case .inkSoft: return rgb(15, 58, 44)
        }
    }

    /// Dark glass at the chosen opacity, mixed toward the PB mint by `mint` (0…100).
    static func cardFill(mint: Int, opacity: Int) -> CGColor {
        let t = CGFloat(mint) / 100, base = CGFloat(opacity) / 100
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * t) / 255 }
        return CGColor(srgbRed: mix(10, 113), green: mix(12, 243), blue: mix(16, 193), alpha: base + (0.92 - base) * t)
    }
}
