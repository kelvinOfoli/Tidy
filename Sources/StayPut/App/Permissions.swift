import AppKit
import ApplicationServices

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompts for anything still missing. Each prompt appears once per app.
    static func requestMissing() {
        if !accessibility {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        if !screenRecording {
            _ = CGRequestScreenCaptureAccess()
        }
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    @MainActor
    static func explainScreenRecording(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "StayPut can't see your windows yet"
        alert.informativeText = """
        Turn on StayPut under Privacy & Security › Screen & System Audio Recording, then try again. \
        StayPut only uses it to draw window thumbnails; nothing is recorded or sent anywhere.

        (\(error.localizedDescription))
        """
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openScreenRecordingSettings() }
    }

    private static func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }
}
