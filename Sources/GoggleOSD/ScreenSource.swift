import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

public enum ScreenSourceError: Error, CustomStringConvertible {
    case noDisplay
    case noWindow(String, candidates: [String])

    public var description: String {
        switch self {
        case .noDisplay: return "no display to capture"
        case .noWindow(let q, let c): return "no on-screen window matches “\(q)”. Some that do exist: " + c.prefix(12).joined(separator: ", ")
        }
    }
}

/// ScreenCaptureKit frames of the main display or of one window, scaled (aspect kept) to the pane size, BGRA.
/// Needs Screen Recording permission for the app the command runs in (Terminal, the Claude app…).
public final class ScreenSource: NSObject, SCStreamOutput {
    public let width: Int
    public let height: Int
    public let fps: Int
    public let windowQuery: String?
    private var resolved: (SCWindow, String)?
    public private(set) var what = ""
    private var stream: SCStream?
    private var onFrame: ((CVPixelBuffer) -> Void)?
    private let queue = DispatchQueue(label: "goggle-osd.capture")
    /// Capture the screen where the window is instead of the window itself, title bar cropped so the picture has the
    /// output's shape, cursor hidden. For games: window capture of their Metal layer can come back empty (cursor only).
    public var screenRegion = false

    public init(width: Int, height: Int, fps: Int = 60, window: String? = nil) {
        (self.width, self.height, self.fps, self.windowQuery) = (width, height, fps, window)
    }

    /// A window already looked up (`findWindow`), so several sources never pick the same one.
    public init(width: Int, height: Int, fps: Int = 60, window: SCWindow, name: String) {
        (self.width, self.height, self.fps, self.windowQuery) = (width, height, fps, name)
        resolved = (window, name)
    }

    /// The largest on-screen window whose "App: title" contains `query`, and that name. Also checks the permission.
    public static func findWindow(_ query: String, excluding taken: Set<CGWindowID> = []) async throws -> (SCWindow, String) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let windows = content.windows.filter {
            $0.windowLayer == 0 && $0.frame.width >= 200 && $0.frame.height >= 150 && !taken.contains($0.windowID)
        }
        func name(_ w: SCWindow) -> String { "\(w.owningApplication?.applicationName ?? "?"): \(w.title ?? "")" }
        let matches = windows.filter { name($0).localizedCaseInsensitiveContains(query) }
        guard let window = matches.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
            throw ScreenSourceError.noWindow(query, candidates: windows.map(name))
        }
        return (window, name(window))
    }

    /// Every query finds its own window (and capture is allowed); throws the first that doesn't.
    public static func checkWindows(_ queries: [String]) async throws {
        var taken = Set<CGWindowID>()
        for q in queries { taken.insert(try await findWindow(q, excluding: taken).0.windowID) }
    }

    public func start(onFrame: @escaping (CVPixelBuffer) -> Void) async throws {
        self.onFrame = onFrame
        let filter: SCContentFilter
        if let q = windowQuery {
            let found: (SCWindow, String)
            if let resolved { found = resolved } else { found = try await Self.findWindow(q) }
            let (window, name) = found
            if screenRegion {
                let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                let mid = CGPoint(x: window.frame.midX, y: window.frame.midY)
                guard let display = content.displays.first(where: { $0.frame.contains(mid) }) ?? content.displays.first
                else { throw ScreenSourceError.noDisplay }
                filter = SCContentFilter(display: display, excludingWindows: [])
                regionRect = Self.contentRect(window.frame, display: display.frame, aspect: Double(width) / Double(height))
                follow = (window.windowID, display.frame)
                what = "screen region of “\(name)” \(Int(regionRect!.width))x\(Int(regionRect!.height)) pt"
            } else {
                filter = SCContentFilter(desktopIndependentWindow: window)
                what = "window “\(name)”"
            }
        } else {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
            else { throw ScreenSourceError.noDisplay }
            filter = SCContentFilter(display: display, excludingWindows: [])
            what = "main display \(display.width)x\(display.height)"
        }
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = 4
        config.showsCursor = regionRect == nil
        if let regionRect { config.sourceRect = regionRect }
        config.scalesToFit = true
        config.preservesAspectRatio = true
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        if follow != nil { startFollowing(config) }
    }

    private var regionRect: CGRect?
    private var follow: (window: CGWindowID, display: CGRect)?
    private var follower: Task<Void, Never>?
    /// The captured screen region changed (the window moved), in display points.
    public var onRegion: ((CGRect) -> Void)?

    /// Screen-region mode: the region follows the window twice a second.
    private func startFollowing(_ config: SCStreamConfiguration) {
        follower = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let follow = self.follow, let stream = self.stream,
                      let window = try? await Self.window(id: follow.window) else { continue }
                let rect = Self.contentRect(window.frame, display: follow.display, aspect: Double(self.width) / Double(self.height))
                guard rect != self.regionRect else { continue }
                self.regionRect = rect
                config.sourceRect = rect
                try? await stream.updateConfiguration(config)
                self.onRegion?(rect)
            }
        }
    }

    /// The window's frame in display-local points, minus the title bar: the bottom part with the output's aspect ratio
    /// (or the whole frame when it is wider than that).
    static func contentRect(_ frame: CGRect, display: CGRect, aspect: Double) -> CGRect {
        var r = frame.offsetBy(dx: -display.minX, dy: -display.minY)
        let h = min(r.height, (r.width / aspect).rounded())
        r.origin.y += r.height - h   // screen coordinates grow downwards: the title bar is at the top
        r.size.height = h
        return r
    }

    public func stop() async {
        follower?.cancel()
        try? await stream?.stopCapture()
        stream = nil
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let buffer = sample.imageBuffer else { return }
        // Only complete frames: idle and blank ones carry no new picture.
        if let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
           let raw = info[.status] as? Int, let status = SCFrameStatus(rawValue: raw), status != .complete { return }
        onFrame?(buffer)
    }
}
