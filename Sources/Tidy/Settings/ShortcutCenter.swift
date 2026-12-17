import AppKit
import TidyCore

/// Owns the global shortcut that opens the overview, so the menu and the Settings page
/// agree on it and can change it.
@MainActor
final class ShortcutCenter: ObservableObject {
    @Published private(set) var shortcut: Shortcut
    @Published private(set) var isRegistered = false
    private var hotKey: HotKey?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        self.shortcut = AppSettings.shortcut
        register()
    }

    /// Turns the shortcut off while the Settings page records a new one.
    func suspend() {
        hotKey = nil
        isRegistered = false
    }

    func resume() {
        if hotKey == nil { register() }
    }

    /// Switches to a new shortcut. Returns a message if it could not be used.
    func set(_ new: Shortcut) -> String? {
        guard new.isValid else { return "Add ⌘, ⌃ or ⌥ to the shortcut, or use a function key." }
        hotKey = nil
        if let key = makeHotKey(new) {
            hotKey = key
            shortcut = new
            AppSettings.shortcut = new
            isRegistered = true
            Log.write("shortcut set to \(new.displayString)")
            return nil
        }
        register()
        return "\(new.displayString) is already taken by another app."
    }

    private func register() {
        hotKey = makeHotKey(shortcut)
        isRegistered = hotKey != nil
        if hotKey == nil { Log.write("shortcut \(shortcut.displayString) is taken by another app") }
    }

    private func makeHotKey(_ s: Shortcut) -> HotKey? {
        HotKey(keyCode: Int(s.keyCode), modifiers: Int(s.modifiers)) { [weak self] in self?.action() }
    }
}

extension Shortcut {
    /// For NSMenuItem: the key equivalent and modifier mask, when the key can be shown in a menu.
    var menuKeyEquivalent: (key: String, mask: NSEvent.ModifierFlags)? {
        let key: String
        if keyLabel == "Space" { key = " " } else if keyLabel.count == 1, keyLabel.first!.isLetter || keyLabel.first!.isNumber {
            key = keyLabel.lowercased()
        } else { return nil }
        var mask: NSEvent.ModifierFlags = []
        if modifiers & Shortcut.command != 0 { mask.insert(.command) }
        if modifiers & Shortcut.option != 0 { mask.insert(.option) }
        if modifiers & Shortcut.control != 0 { mask.insert(.control) }
        if modifiers & Shortcut.shift != 0 { mask.insert(.shift) }
        return (key, mask)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= command }
        if flags.contains(.option) { m |= option }
        if flags.contains(.control) { m |= control }
        if flags.contains(.shift) { m |= shift }
        return m
    }
}
