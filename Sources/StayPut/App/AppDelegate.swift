import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private let overlay = OverlayController()

    // ⌃⌥Space. Mission Control keeps its own shortcuts; this one sits next to them.
    static let shortcutKeyCode = kVK_Space
    static let shortcutModifiers = controlKey | optionKey
    static let shortcutLabel = "⌃⌥Space"

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "StayPut")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        hotKey = HotKey(keyCode: Self.shortcutKeyCode, modifiers: Self.shortcutModifiers) { [weak self] in
            self?.overlay.toggle()
        }
        if hotKey == nil {
            NSLog("StayPut: \(Self.shortcutLabel) is taken by another app; use the menu bar icon instead.")
        }

        Permissions.requestMissing()
        overlay.startPrewarming()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let show = NSMenuItem(title: "Show Windows", action: #selector(showOverlay), keyEquivalent: " ")
        show.keyEquivalentModifierMask = [.control, .option]
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())

        menu.addItem(permissionItem(
            "Accessibility", granted: Permissions.accessibility,
            why: "needed to close and switch windows", action: #selector(openAccessibility)
        ))
        menu.addItem(permissionItem(
            "Screen Recording", granted: Permissions.screenRecording,
            why: "needed for thumbnails", action: #selector(openScreenRecording)
        ))
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit StayPut", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func permissionItem(_ name: String, granted: Bool, why: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: granted ? "\(name): on" : "Turn on \(name)… (\(why))",
                              action: granted ? nil : action, keyEquivalent: "")
        item.target = self
        item.state = granted ? .on : .off
        return item
    }

    @objc private func showOverlay() {
        // Let the menu finish closing first, or the panel can't take the keyboard.
        DispatchQueue.main.async { [overlay] in Task { await overlay.show() } }
    }

    @objc private func openAccessibility() { Permissions.openAccessibilitySettings() }
    @objc private func openScreenRecording() { Permissions.openScreenRecordingSettings() }
}
