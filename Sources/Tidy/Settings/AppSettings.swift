import Foundation
import TidyCore

enum TopBarStyle: String, CaseIterable, Identifiable {
    case none, count, countAndHints
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: "Nothing"
        case .count: "Window count"
        case .countAndHints: "Window count and shortcuts"
        }
    }
}

enum DesktopScope: String, CaseIterable, Identifiable {
    case all, current
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "All desktops"
        case .current: "Current desktop"
        }
    }
}

/// Every setting lives in UserDefaults under these keys. SwiftUI views bind to the same
/// keys with @AppStorage; everything else reads through here.
enum AppSettings {
    enum Key {
        static let shortcut = "shortcut"
        static let topBar = "topBar"
        static let desktopScope = "desktopScope"
        static let showMinimised = "showMinimised"
        static let confirmQuit = "confirmQuit"
        static let keystrokeFallback = "keystrokeFallback"
    }

    private static var defaults: UserDefaults { .standard }

    static func registerDefaults() {
        defaults.register(defaults: [
            Key.topBar: TopBarStyle.none.rawValue,
            Key.desktopScope: DesktopScope.all.rawValue,
            Key.showMinimised: true,
            Key.confirmQuit: true,
            Key.keystrokeFallback: true,
        ])
    }

    static var shortcut: Shortcut {
        get {
            guard let data = defaults.data(forKey: Key.shortcut),
                  let s = try? JSONDecoder().decode(Shortcut.self, from: data) else { return .default }
            return s
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.shortcut) }
    }

    static var topBar: TopBarStyle { TopBarStyle(rawValue: defaults.string(forKey: Key.topBar) ?? "") ?? .none }
    static var desktopScope: DesktopScope { DesktopScope(rawValue: defaults.string(forKey: Key.desktopScope) ?? "") ?? .all }
    static var showMinimised: Bool { defaults.bool(forKey: Key.showMinimised) }
    static var keystrokeFallback: Bool { defaults.bool(forKey: Key.keystrokeFallback) }
    static var confirmQuit: Bool {
        get { defaults.bool(forKey: Key.confirmQuit) }
        set { defaults.set(newValue, forKey: Key.confirmQuit) }
    }
}
