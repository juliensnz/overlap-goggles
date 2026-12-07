import CoreGraphics
import CoreText
import Foundation

/// Draws `LapOSDState` into a transparent pane: a dark rounded card with the lap counter, last lap and delta on
/// the left and the big running time on the right. Core Graphics + Core Text only, so it runs on the Mac and on
/// the phone alike. Sizes scale with the pane height (designed at 128 px).
public struct LapOSDRenderer {
    public let width: Int
    public let height: Int
    /// Card opacity: enough to read white digits over a bright sky, little enough to see the gate through it.
    public var backdropAlpha: CGFloat = 0.5

    /// Default pane: 560×128 (multiples of 16, so the encoder's macroblocks never straddle colour and alpha).
    public init(width: Int = 560, height: Int = 128) {
        precondition(width % 2 == 0 && height % 2 == 0, "the bridge wants even pane sizes")
        self.width = width
        self.height = height
    }

    public func render(_ state: LapOSDState) -> BGRAImage { render(state.lines) }

    public func render(_ lines: OSDLines) -> BGRAImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: BGRAImage.bitmapInfo.rawValue)!
            draw(lines, in: ctx)
        }
        return BGRAImage.fromPremultiplied(width: width, height: height, bytes)
    }

    private var scale: CGFloat { CGFloat(height) / 128 }

    private func draw(_ lines: OSDLines, in ctx: CGContext) {
        let w = CGFloat(width), h = CGFloat(height), s = scale
        let card = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: 2 * s, dy: 2 * s)
        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 18 * s, cornerHeight: 18 * s, transform: nil))
        ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.05, blue: 0.07, alpha: backdropAlpha))
        ctx.fillPath()

        // A soft dark halo keeps edges readable where the card is light-struck.
        ctx.setShadow(offset: .zero, blur: 3 * s, color: CGColor(gray: 0, alpha: 0.9))
        let pad = 22 * s
        let small = Self.font(size: 24 * s, bold: true)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let dim = CGColor(srgbRed: 0.82, green: 0.85, blue: 0.9, alpha: 1)

        // Left column, top to bottom: counter, last lap, delta.
        let rowTop = h - pad - 18 * s
        text(lines.label, font: small, color: white, at: CGPoint(x: pad, y: rowTop), in: ctx)
        if let detail = lines.detail {
            text(detail, font: Self.font(size: 22 * s, bold: false), color: dim,
                 at: CGPoint(x: pad, y: rowTop - 34 * s), in: ctx)
        }
        if let delta = lines.delta {
            let color = delta.faster ? CGColor(srgbRed: 0.25, green: 0.95, blue: 0.45, alpha: 1)
                                     : CGColor(srgbRed: 1, green: 0.42, blue: 0.32, alpha: 1)
            text(delta.text, font: small, color: color, at: CGPoint(x: pad, y: rowTop - 68 * s), in: ctx)
        }

        // Main time, right-aligned and vertically centred.
        let big = Self.font(size: 72 * s, bold: true)
        let line = Self.line(lines.main, font: big, color: white)
        ctx.textPosition = .zero   // image bounds are measured from the current text position
        let bounds = CTLineGetImageBounds(line, ctx)
        let x = w - pad - bounds.maxX
        let y = (h - bounds.height) / 2 - bounds.minY
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
    }

    private func text(_ string: String, font: CTFont, color: CGColor, at point: CGPoint, in ctx: CGContext) {
        ctx.textPosition = point
        CTLineDraw(Self.line(string, font: font, color: color), ctx)
    }

    private static func line(_ string: String, font: CTFont, color: CGColor) -> CTLine {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
    }

    /// The system font with tabular digits, so a running clock doesn't jitter sideways.
    static func font(size: CGFloat, bold: Bool) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let feature: [CFString: Any] = [kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
                                        kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector]
        let desc = CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: [feature]] as CFDictionary)
        return CTFontCreateCopyWithAttributes(base, size, nil, desc)
    }
}
