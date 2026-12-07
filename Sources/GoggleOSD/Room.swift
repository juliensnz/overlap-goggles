import CoreImage
import CoreVideo
import Foundation

/// Windows on a ring around the viewer, left to right, side by side with `gapDegrees` between them, the middle of
/// the row straight ahead. Sizes in panel pixels; angles in degrees (≈ 49.5 px per degree on the goggles).
public struct RoomLayout {
    public struct Slot: Equatable { public var yaw: Double; public var width: Int; public var height: Int }
    public var slots: [Slot]
    public var pixelsPerDegree: Double

    public init(sizes: [(width: Int, height: Int)], gapDegrees: Double = 4, pixelsPerDegree: Double = 49.5) {
        self.pixelsPerDegree = pixelsPerDegree
        let widths = sizes.map { Double($0.width) / pixelsPerDegree }
        let total = widths.reduce(0, +) + gapDegrees * Double(max(sizes.count - 1, 0))
        var left = -total / 2
        slots = zip(sizes, widths).map { size, w in
            defer { left += w + gapDegrees }
            return Slot(yaw: left + w / 2, width: size.width, height: size.height)
        }
    }

    /// Where a slot's top-left lands on the panel for a view direction (flat approximation; fine at 39° across).
    /// Head right (+yaw) moves the room left; head up (+pitch) moves it down.
    public func origin(of slot: Slot, yaw: Double, pitch: Double,
                       panel: (width: Int, height: Int) = (BridgeProtocol.panelWidth, BridgeProtocol.panelHeight)) -> (x: Double, y: Double) {
        var d = (slot.yaw - yaw).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        let x = Double(panel.width) / 2 + d * pixelsPerDegree - Double(slot.width) / 2
        let y = Double(panel.height) / 2 + pitch * pixelsPerDegree - Double(slot.height) / 2
        return (x, y)
    }
}

/// Draws the view of the room: every window where it falls for the head direction, black around them (GPU, Core
/// Image), into a full-panel BGRA buffer for the encoder.
public final class RoomRenderer {
    public let width: Int, height: Int
    private let ci = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    private var pool: CVPixelBufferPool?
    private let placeholder = CIImage(color: CIColor(red: 0.12, green: 0.12, blue: 0.14))

    public init(width: Int = BridgeProtocol.panelWidth, height: Int = BridgeProtocol.panelHeight) {
        (self.width, self.height) = (width, height)
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                                      kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                                      kCVPixelBufferIOSurfacePropertiesKey: [:]]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    }

    /// The focused window's outline (mint, as in the app).
    private let outline = CIImage(color: CIColor(red: 0x71 / 255, green: 0xF3 / 255, blue: 0xC1 / 255))

    /// `pictures[i]` belongs to `layout.slots[i]`; nil draws a grey placeholder until its first frame. `focused` gets
    /// an outline: the window that has the Mac's keyboard and pointer.
    public func render(_ layout: RoomLayout, pictures: [CVPixelBuffer?], yaw: Double, pitch: Double,
                       focused: Int? = nil) throws -> CVPixelBuffer {
        guard let pool else { throw VideoError.noOutput }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { throw VideoError.noOutput }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        var image = CIImage(color: .black).cropped(to: frame)
        for (i, (slot, picture)) in zip(layout.slots, pictures).enumerated() {
            let o = layout.origin(of: slot, yaw: yaw, pitch: pitch, panel: (width, height))
            // Core Image's origin is bottom-left.
            let rect = CGRect(x: o.x, y: Double(height) - o.y - Double(slot.height), width: Double(slot.width), height: Double(slot.height))
            guard rect.intersects(frame) else { continue }
            let tile: CIImage
            if let picture {
                let src = CIImage(cvPixelBuffer: picture)
                let sx = rect.width / src.extent.width, sy = rect.height / src.extent.height
                tile = src.transformed(by: CGAffineTransform(scaleX: sx, y: sy).concatenating(.init(translationX: rect.minX, y: rect.minY)))
            } else {
                tile = placeholder.cropped(to: rect)
            }
            image = tile.composited(over: image)
            if i == focused {
                let t = 4.0
                for edge in [CGRect(x: rect.minX - t, y: rect.minY - t, width: rect.width + 2 * t, height: t),
                             CGRect(x: rect.minX - t, y: rect.maxY, width: rect.width + 2 * t, height: t),
                             CGRect(x: rect.minX - t, y: rect.minY, width: t, height: rect.height),
                             CGRect(x: rect.maxX, y: rect.minY, width: t, height: rect.height)] {
                    image = outline.cropped(to: edge).composited(over: image)
                }
            }
        }
        ci.render(image.cropped(to: frame), to: out)
        return out
    }
}
