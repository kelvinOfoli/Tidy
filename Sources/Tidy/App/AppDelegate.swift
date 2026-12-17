import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let overlay = OverlayController()
    private var shortcuts: ShortcutCenter!
    private var settings: SettingsWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppSettings.registerDefaults()

        shortcuts = ShortcutCenter { [weak self] in self?.overlay.toggle() }
        settings = SettingsWindow(shortcuts: shortcuts)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "Tidy")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        Permissions.requestMissing()
        overlay.startPrewarming()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let shortcut = shortcuts.shortcut
        let show = NSMenuItem(title: "Show Windows", action: #selector(showOverlay), keyEquivalent: "")
        if let equivalent = shortcut.menuKeyEquivalent, shortcuts.isRegistered {
            show.keyEquivalent = equivalent.key
            show.keyEquivalentModifierMask = equivalent.mask
        } else if shortcuts.isRegistered {
            show.title = "Show Windows    \(shortcut.displayString)"
        }
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())

        if !Permissions.accessibility || !Permissions.screenRecording {
            let fix = NSMenuItem(title: "Permissions needed…", action: #selector(openSettings), keyEquivalent: "")
            fix.target = self
            fix.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            menu.addItem(fix)
        }
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Quit Tidy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func showOverlay() {
        // Let the menu finish closing first, or the panel can't take the keyboard.
        DispatchQueue.main.async { [overlay] in Task { await overlay.show() } }
    }

    @objc private func openSettings() {
        DispatchQueue.main.async { [settings] in settings?.show() }
    }
}
