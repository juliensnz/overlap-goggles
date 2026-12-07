import CoreVideo
import Foundation
import Testing
@testable import GoggleOSD

@Suite struct GazeFocusTests {
    let layout = RoomLayout(sizes: [(990, 540), (990, 540), (990, 540)], gapDegrees: 4)   // 20° × 11°, at −24, 0, +24

    @Test func restingOnAWindowFocusesItOnce() {
        var g = GazeFocus(dwell: 0.3)
        #expect(g.update(yaw: 24, pitch: 0, layout: layout, now: 0) == nil)
        #expect(g.update(yaw: 25, pitch: 1, layout: layout, now: 0.2) == nil)    // not long enough yet
        #expect(g.update(yaw: 23, pitch: 0, layout: layout, now: 0.31) == 2)
        #expect(g.update(yaw: 24, pitch: 0, layout: layout, now: 1) == nil)      // already focused: no repeat
    }

    @Test func aGlanceAcrossAWindowChangesNothing() {
        var g = GazeFocus(dwell: 0.3)
        _ = g.update(yaw: -24, pitch: 0, layout: layout, now: 0)
        #expect(g.update(yaw: -24, pitch: 0, layout: layout, now: 0.4) == 0)
        #expect(g.update(yaw: 0, pitch: 0, layout: layout, now: 0.5) == nil)    // passing over the middle one
        #expect(g.update(yaw: 24, pitch: 0, layout: layout, now: 0.6) == nil)
        #expect(g.update(yaw: 24, pitch: 0, layout: layout, now: 0.95) == 2)    // stopped on the right one
    }

    @Test func gapsAndEdgesKeepTheLastFocus() {
        var g = GazeFocus(dwell: 0.1, margin: 1)
        _ = g.update(yaw: 0, pitch: 0, layout: layout, now: 0)
        #expect(g.update(yaw: 0, pitch: 0, layout: layout, now: 0.2) == 1)
        #expect(g.slot(at: 12, pitch: 0, in: layout) == nil)                  // the gap
        #expect(g.slot(at: 9.5, pitch: 0, in: layout) == nil)                 // within 1° of the edge
        #expect(g.slot(at: 0, pitch: 6, in: layout) == nil)                   // above the windows
        #expect(g.update(yaw: 12, pitch: 0, layout: layout, now: 1) == nil)
        #expect(g.focused == 1)
    }

    @Test func theFocusedWindowIsOutlined() throws {
        let one = RoomLayout(sizes: [(400, 300)])
        let r = RoomRenderer(width: 960, height: 540)
        let plain = try r.render(one, pictures: [nil], yaw: 0, pitch: 0)
        let lit = try r.render(one, pictures: [nil], yaw: 0, pitch: 0, focused: 0)
        func green(_ b: CVPixelBuffer, _ x: Int, _ y: Int) -> UInt8 {
            CVPixelBufferLockBaseAddress(b, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
            return CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)[y * CVPixelBufferGetBytesPerRow(b) + x * 4 + 1]
        }
        // The window spans x 280…680: just outside its left edge, black without focus, mint with.
        #expect(green(plain, 278, 270) < 10)
        #expect(green(lit, 278, 270) > 200)
    }
}
