import AppKit
import Carbon.HIToolbox

/// Fallback for windows an app does not expose to Accessibility: bring that exact window
/// to the front and send its app ⌘W, as if you had pressed it yourself.
enum KeystrokeClose {
    /// The app's frontmost normal window on screen, in window-server stacking order.
    static func frontWindow(of pid: pid_t) -> CGWindowID? {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        for entry in list {
            guard (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (entry[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
            return (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value
        }
        return nil
    }

    static func sendCommandW(to pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_W), keyDown: isDown)
            event?.flags = .maskCommand
            event?.postToPid(pid)
        }
    }
}
