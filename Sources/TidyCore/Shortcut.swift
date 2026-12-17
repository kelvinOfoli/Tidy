import Foundation

/// A global keyboard shortcut: a key code plus Carbon modifier bits.
public struct Shortcut: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32
    /// What to show for the key itself, e.g. "Space" or "K".
    public var keyLabel: String

    // Carbon modifier bits (same values as Carbon.HIToolbox's cmdKey, shiftKey, …).
    public static let command: UInt32 = 0x0100
    public static let shift: UInt32 = 0x0200
    public static let option: UInt32 = 0x0800
    public static let control: UInt32 = 0x1000

    public static let `default` = Shortcut(keyCode: 49, modifiers: control | option, keyLabel: "Space")

    public init(keyCode: UInt32, modifiers: UInt32, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    /// In the order macOS menus use: ⌃⌥⇧⌘ then the key.
    public var displayString: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "⌃" }
        if modifiers & Self.option != 0 { s += "⌥" }
        if modifiers & Self.shift != 0 { s += "⇧" }
        if modifiers & Self.command != 0 { s += "⌘" }
        return s + keyLabel
    }

    /// A global shortcut needs ⌘, ⌃ or ⌥ so it can't swallow normal typing.
    /// Function keys are fine on their own.
    public var isValid: Bool {
        modifiers & (Self.command | Self.control | Self.option) != 0 || Self.functionKeys[keyCode] != nil
    }

    /// Label for a key, from its code and the character it types (if any).
    public static func label(forKeyCode code: UInt32, characters: String?) -> String {
        if let name = specialKeys[code] ?? functionKeys[code] { return name }
        if let c = characters?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { return c.uppercased() }
        return "Key \(code)"
    }

    static let specialKeys: [UInt32: String] = [
        49: "Space", 36: "↩", 76: "⌤", 48: "⇥", 51: "⌫", 117: "⌦", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    static let functionKeys: [UInt32: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]
}
