import AppKit
import ApplicationServices

enum CloseRoute: Equatable {
    /// Press the window's own close button.
    case button
    /// No reachable close button: bring the window forward and send ⌘W.
    case keystroke
    /// The app has disabled this window's close button on purpose.
    case blocked
}

/// Finds and keeps the Accessibility handle for each window, which is what we need to
/// press its close button or raise it. Safe to call from any thread.
final class AXWindows: @unchecked Sendable {
    private let lock = NSLock()
    private var elements: [CGWindowID: AXUIElement] = [:]
    /// Pids we already token-scanned, so we only rescan when a new window id shows up.
    private var scannedWindows: [pid_t: Set<CGWindowID>] = [:]
    /// Highest element id that turned out to be a window, per app. Ids only grow, so
    /// windows opened later are found by scanning upward from here.
    private var highestWindowElement: [pid_t: UInt64] = [:]
    /// A scan gives up this many ids past the last window it found (or past its start).
    /// Window ids in one app are rarely more than ~12k apart; 30k ids takes well under a second.
    static let scanSlack: UInt64 = 30_000
    /// One scan per app at a time; a second caller waits and then reuses the result.
    private var scanLocks: [pid_t: NSLock] = [:]

    init() {
        // Never let one hung app freeze the overlay.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Test hook: treat these windows as if their app hid them from Accessibility.
    var simulateUnreachable: Set<CGWindowID> {
        get { lock.withLock { _simulateUnreachable } }
        set { lock.withLock { _simulateUnreachable = newValue } }
    }
    private var _simulateUnreachable: Set<CGWindowID> = []

    func element(for id: CGWindowID) -> AXUIElement? {
        lock.withLock { elements[id] }
    }

    /// Fast path: each app's AXWindows list. Only covers the current Space and minimised windows.
    func refreshListed(pids: Set<pid_t>) {
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            for w in (Self.attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                if let id = AXPrivate.windowID(of: w) { store(id, w) }
            }
        }
    }

    /// Slow path for windows on other Spaces. Scans one app's element ids until every
    /// wanted window is found or the range runs out. Runs in the background.
    func resolve(pid: pid_t, windows wanted: Set<CGWindowID>) {
        // Without permission every lookup fails; don't remember those as "already tried".
        guard Self.isTrusted else { return }
        let scanLock = lock.withLock { () -> NSLock in
            if let l = scanLocks[pid] { return l }
            let l = NSLock()
            scanLocks[pid] = l
            return l
        }
        scanLock.lock()
        defer { scanLock.unlock() }
        var missing = lock.withLock { wanted.filter { elements[$0] == nil } }
        let (alreadyTried, highest) = lock.withLock { (scannedWindows[pid] ?? [], highestWindowElement[pid]) }
        missing.subtract(alreadyTried)
        guard !missing.isEmpty else { return }

        var start: UInt64 = highest.map { $0 > 2000 ? $0 - 2000 : 0 } ?? 0
        var end = start + Self.scanSlack
        let chunk: UInt64 = 1000
        while !missing.isEmpty, start < end {
            for (elementID, el) in AXPrivate.elementsByToken(pid: pid, range: start..<(start + chunk)) {
                // Match on role, not subrole: some apps report their
                // normal windows as AXSystemFloatingWindow.
                guard (Self.attr(el, kAXRoleAttribute) as? String) == kAXWindowRole,
                      let id = AXPrivate.windowID(of: el) else { continue }
                store(id, el)
                missing.remove(id)
                lock.withLock { highestWindowElement[pid] = max(highestWindowElement[pid] ?? 0, elementID) }
                end = max(end, elementID + Self.scanSlack)
            }
            start += chunk
        }
        lock.withLock { scannedWindows[pid, default: []].formUnion(wanted) }
    }

    func forget(_ id: CGWindowID) {
        lock.withLock { _ = elements.removeValue(forKey: id) }
    }

    // MARK: Queries

    func isMinimized(_ id: CGWindowID) -> Bool {
        guard let el = element(for: id) else { return false }
        return (Self.attr(el, kAXMinimizedAttribute) as? Bool) ?? false
    }

    /// True when we had a handle for the window and the app says it no longer exists.
    func isElementDead(_ id: CGWindowID) -> Bool {
        guard !simulateUnreachable.contains(id), let el = element(for: id) else { return false }
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v) == .invalidUIElement
    }

    func route(_ id: CGWindowID) -> CloseRoute {
        if simulateUnreachable.contains(id) { return .keystroke }
        guard let el = element(for: id), let raw = Self.attr(el, kAXCloseButtonAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .keystroke }
        if (Self.attr(raw as! AXUIElement, kAXEnabledAttribute) as? Bool) == false { return .blocked }
        return .button
    }

    // MARK: Actions

    /// Presses the window's own close button, exactly like clicking the red dot.
    func close(_ id: CGWindowID) -> Bool {
        guard let button = closeButton(id) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    func raise(_ id: CGWindowID) {
        guard let el = element(for: id) else { return }
        if (Self.attr(el, kAXMinimizedAttribute) as? Bool) == true {
            AXUIElementSetAttributeValue(el, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(el, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    // MARK: Helpers

    private func closeButton(_ id: CGWindowID) -> AXUIElement? {
        guard !simulateUnreachable.contains(id), let el = element(for: id), let raw = Self.attr(el, kAXCloseButtonAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let button = raw as! AXUIElement
        if (Self.attr(button, kAXEnabledAttribute) as? Bool) == false { return nil }
        return button
    }

    private func store(_ id: CGWindowID, _ el: AXUIElement) {
        lock.withLock { elements[id] = el }
    }

    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
}
