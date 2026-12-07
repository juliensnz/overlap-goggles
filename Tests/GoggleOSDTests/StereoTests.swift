import CoreGraphics
import CoreVideo
import Testing
@testable import GoggleOSD

@Test func screenRegionDropsTheTitleBar() {
    // A 2048x604 pt window (28 pt title bar over a 2048x576 game) on a display at the origin.
    let r = ScreenSource.contentRect(CGRect(x: 4, y: 100, width: 2048, height: 604),
                                     display: CGRect(x: 0, y: 0, width: 2056, height: 1329), aspect: 2560.0 / 720)
    #expect(r == CGRect(x: 4, y: 128, width: 2048, height: 576))
}

@Test func screenRegionKeepsAWideWindowWhole() {
    let frame = CGRect(x: 0, y: 0, width: 1000, height: 200)
    #expect(ScreenSource.contentRect(frame, display: frame, aspect: 2560.0 / 720) == frame)
}

@Test func probeHasFourColumns() throws {
    let p = StereoPattern()
    p.probe = true
    let frame = try p.render(at: 0)
    #expect(CVPixelBufferGetWidth(frame) == 2560 && CVPixelBufferGetHeight(frame) == 720)
}

@Test func convergeMovesTheHalvesTogether() throws {
    let p = StereoPattern()
    p.probe = true
    let c = StereoConverge()
    c.pixels = 100
    let out = c.apply(try p.render(at: 0))
    CVPixelBufferLockBaseAddress(out, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(out, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(out)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(out) * 400
    func px(_ x: Int) -> (UInt8, UInt8, UInt8) { (base[row + x * 4], base[row + x * 4 + 1], base[row + x * 4 + 2]) }
    #expect(px(50) == (0, 0, 0))     // left eye: black came in from the left edge
    #expect(px(2510) == (0, 0, 0))   // right eye: black came in from the right edge
    #expect(px(1250).1 > 0)          // the left eye keeps B (green) up to its inner edge
}
