import AppKit
import ApplicationServices

/// The window id behind an accessibility window element. Private, but the only exact match between ScreenCaptureKit's
/// window ids and AX windows (titles repeat, frames change); used by most window managers.
@_silgen_name("_AXUIElementGetWindow")
private func axWindowID(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Gives a Mac window the keyboard (its app in front, that window raised and main) and, optionally, the pointer.
/// Raising one exact window needs Accessibility permission; without it the app comes forward with its own front window.
enum WindowFocuser {
    static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that adds Goggle Room to Accessibility (once; after that the switch is in Settings).
    static func askForPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    static func focus(windowID: CGWindowID, pid: pid_t, movePointer: Bool) {
        var raised = false
        if trusted {
            let app = AXUIElementCreateApplication(pid)
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
               let windows = value as? [AXUIElement],
               let window = windows.first(where: { var id: CGWindowID = 0; return axWindowID($0, &id) == .success && id == windowID }) {
                AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
            }
        }
        if !raised { NSRunningApplication(processIdentifier: pid)?.activate() }
        if movePointer, let frame = bounds(of: windowID), !frame.contains(NSEvent.mouseLocationTopLeft) {
            CGWarpMouseCursorPosition(CGPoint(x: frame.midX, y: frame.midY))
            CGAssociateMouseAndMouseCursorPosition(1)   // no dead time after the warp
        }
    }

    /// The window's frame in global top-left coordinates (what the pointer warp takes). Needs no permission.
    static func bounds(of windowID: CGWindowID) -> CGRect? {
        guard let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let dict = info.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dict as CFDictionary)
    }
}

extension NSEvent {
    /// The pointer in global top-left coordinates (CGEvent's), not AppKit's bottom-left.
    static var mouseLocationTopLeft: CGPoint { CGEvent(source: nil)?.location ?? .zero }
}
