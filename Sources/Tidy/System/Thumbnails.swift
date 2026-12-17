import AppKit
import ScreenCaptureKit

/// Captures window thumbnails with ScreenCaptureKit, several at a time, and remembers the
/// last one per window so reopening the overlay shows something immediately.
@MainActor
final class Thumbnails {
    private(set) var cache: [CGWindowID: NSImage] = [:]

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Calls `onImage` on the main actor as each thumbnail arrives.
    func capture(_ windows: [WindowInfo], maxWidth: CGFloat, onImage: @escaping @MainActor (CGWindowID, NSImage) -> Void) async {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        await withTaskGroup(of: (CGWindowID, CGImage?).self) { group in
            var queue = windows[...]
            func addNext() {
                guard let w = queue.popFirst() else { return }
                let sc = w.scWindow
                group.addTask {
                    (sc.windowID, try? await Self.grab(sc, maxWidth: maxWidth, scale: scale))
                }
            }
            for _ in 0..<6 { addNext() }
            for await (id, image) in group {
                if let image {
                    let ns = NSImage(cgImage: image, size: .zero)
                    cache[id] = ns
                    onImage(id, ns)
                }
                addNext()
            }
        }
    }

    func forget(_ id: CGWindowID) { cache[id] = nil }

    nonisolated private static func grab(_ window: SCWindow, maxWidth: CGFloat, scale: CGFloat) async throws -> CGImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        let factor = min(1, maxWidth / max(window.frame.width, 1))
        config.width = max(1, Int(window.frame.width * factor * scale))
        config.height = max(1, Int(window.frame.height * factor * scale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
