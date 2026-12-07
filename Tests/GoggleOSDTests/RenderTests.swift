import Testing
@testable import GoggleOSD

@Suite struct RenderTests {
    @Test func timesLookLikeTheApp() {
        #expect(OSDTime.lap(12.345) == "12.35")
        #expect(OSDTime.lap(65.2) == "1:05.20")
        #expect(OSDTime.running(7.39) == "7.3")
        #expect(OSDTime.running(61.05) == "1:01.0")
        #expect(OSDTime.delta(-0.452) == OSDDelta(text: "−0.45", faster: true))
        #expect(OSDTime.delta(1.91) == OSDDelta(text: "+1.91", faster: false))
    }

    @Test func lapsKeepBestAndDelta() {
        let s = LapOSDState(phase: .racing(currentLap: 0), lapsTotal: 3).addingLap(13.42).addingLap(12.97).addingLap(14.0)
        #expect(s.bestLap == 12.97)
        #expect(abs((s.lastDelta ?? 0) - 1.03) < 1e-9)
        #expect(s.phase == .finished)
        #expect(s.lines == OSDLines(label: "3 LAPS", main: "12.97", detail: "BEST", delta: nil))
    }

    @Test func runningClockOnlyChangesTheLinesTenTimesASecond() {
        let a = LapOSDState(phase: .racing(currentLap: 3.41)).lines
        let b = LapOSDState(phase: .racing(currentLap: 3.49)).lines
        #expect(a == b)
    }

    @Test func paneIsTransparentAroundTheCardAndOpaqueOnText() {
        let img = LapOSDRenderer().render(LapOSDState(phase: .racing(currentLap: 7.3)))
        #expect(img.width == 560 && img.height == 128)
        #expect(img.alpha(0, 0) == 0)                       // rounded corner
        let card = img.alpha(img.width / 2, 4)               // card edge, no text
        #expect(card > 100 && card < 160)
        let opaque = (0..<img.width * img.height).filter { img.pixels[$0 * 4 + 3] == 255 }.count
        #expect(opaque > 500)                                 // the digits
    }

    @Test func packingPutsAlphaInTheRightHalf() {
        var pane = BGRAImage(width: 4, height: 2)
        pane.pixels[0..<4] = [10, 20, 30, 128]
        let packed = AlphaPacking.pack(pane)
        #expect(packed.width == 8)
        #expect(Array(packed.pixels[0..<4]) == [10, 20, 30, 255])
        #expect(Array(packed.pixels[16..<20]) == [128, 128, 128, 255])
        #expect(Array(packed.pixels[4..<8]) == [12, 10, 8, 255])    // transparent: dark, not black-on-white bleed
        #expect(AlphaPacking.unpack(packed).pixels[0..<4] == [10, 20, 30, 128])
    }

    @Test func compositingBlendsLikeThePlane() {
        let bg = BGRAImage(width: 1, height: 1, pixels: [0, 0, 200, 255])
        let top = BGRAImage(width: 1, height: 1, pixels: [255, 255, 255, 128])
        #expect(bg.compositing(top, x: 0, y: 0).pixels == [128, 128, 228, 255])
    }
}
