import AppKit
import ScreenCaptureKit

struct WindowInfo: Identifiable {
    let id: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let frame: CGRect
    let isMinimized: Bool
    let scWindow: SCWindow
    let icon: NSImage?

    var displayTitle: String { title.isEmpty ? appName : title }
}

struct WindowSection {
    let title: String
    let isCurrent: Bool
    let windows: [WindowInfo]
    var isMinimised = false
}

/// Takes a snapshot of every real window across all Spaces and displays, grouped by Space.
enum WindowCatalog {
    /// System processes whose layer-0 windows are not things a person would want to close.
    private static let ignoredBundleIDs: Set<String> = [
        "com.apple.dock", "com.apple.WindowManager", "com.apple.controlcenter",
        "com.apple.notificationcenterui", "com.apple.Spotlight", "com.apple.screencaptureui",
        "com.apple.SystemUIServer",
    ]

    static func snapshot(ax: AXWindows) async throws -> [WindowSection] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let me = ProcessInfo.processInfo.processIdentifier

        let candidates = content.windows.filter { w in
            guard let app = w.owningApplication, app.processID != me,
                  !ignoredBundleIDs.contains(app.bundleIdentifier) else { return false }
            return w.windowLayer == 0 && w.frame.width >= 80 && w.frame.height >= 60
        }

        ax.refreshListed(pids: Set(candidates.compactMap { $0.owningApplication?.processID }))
        let spaces = Spaces.all()
        let windowServer = windowServerInfo()

        var bySpace: [UInt64: [WindowInfo]] = [:]
        var minimised: [WindowInfo] = []
        var icons: [pid_t: NSImage?] = [:]

        for w in candidates {
            guard let app = w.owningApplication else { continue }
            let pid = app.processID
            // Fully transparent windows are invisible helpers (InCallService, for one).
            if let alpha = windowServer[w.windowID]?[kCGWindowAlpha as String] as? NSNumber, alpha.doubleValue == 0 { continue }
            let spaceID = Spaces.spaceIDs(for: w.windowID).first { spaces[$0] != nil }
            let isMinimized = ax.isMinimized(w.windowID)
            // Windows that sit on no Space and are not minimised are invisible helpers.
            if spaceID == nil, !isMinimized { continue }
            // On the Space that is showing but not placed on screen: a closed window the app
            // is keeping in memory. (Can only be told apart on the visible Space.)
            if let spaceID, spaces[spaceID]?.isCurrent == true,
               (windowServer[w.windowID]?[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue != true {
                continue
            }
            // Untitled windows we cannot reach through Accessibility are usually panels and popovers.
            if (w.title ?? "").isEmpty, ax.element(for: w.windowID) == nil, spaceID.map({ spaces[$0]?.isCurrent == true }) == true {
                continue
            }

            if icons[pid] == nil { icons[pid] = NSRunningApplication(processIdentifier: pid)?.icon }
            let info = WindowInfo(
                id: w.windowID, pid: pid, appName: app.applicationName, title: w.title ?? "",
                frame: w.frame, isMinimized: isMinimized, scWindow: w, icon: icons[pid] ?? nil
            )
            if let spaceID, !isMinimized {
                bySpace[spaceID, default: []].append(info)
            } else {
                minimised.append(info)
            }
        }

        // SCShareableContent lists windows front to back; keep that order inside each Space.
        var sections = bySpace
            .compactMap { id, windows -> (SpaceInfo, [WindowInfo])? in spaces[id].map { ($0, windows) } }
            .sorted { $0.0.order < $1.0.order }
            .map { WindowSection(title: $0.0.label, isCurrent: $0.0.isCurrent, windows: $0.1) }
        if !minimised.isEmpty {
            sections.append(WindowSection(title: "Minimised", isCurrent: false, windows: minimised, isMinimised: true))
        }
        return sections
    }

    /// Every window the window server knows about, keyed by id. Looking windows up one at a
    /// time with .optionIncludingWindow sometimes misses windows that do exist.
    static func windowServerInfo() -> [CGWindowID: [String: Any]] {
        let list = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
        var out: [CGWindowID: [String: Any]] = [:]
        for entry in list {
            if let id = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value { out[id] = entry }
        }
        return out
    }

    /// True while the window still exists anywhere (any Space, minimised or not).
    static func exists(_ id: CGWindowID) -> Bool {
        windowServerInfo()[id] != nil
    }

    /// True once the window is closed or hidden away. Apps often keep a closed window
    /// around, so "still in the window list" is not enough. It counts as gone when:
    ///   - the window server no longer has it, or
    ///   - its Accessibility handle has gone dead, or
    ///   - it sits on a Space that is showing right now but is not placed on screen, or
    ///   - it is on no Space at all and was not minimised (how Spotify hides on ⌘W).
    static func isGone(_ id: CGWindowID, wasMinimized: Bool, ax: AXWindows) -> Bool {
        guard let entry = windowServerInfo()[id] else { return true }
        if ax.isElementDead(id) { return true }
        guard !wasMinimized, Spaces.isAvailable else { return false }
        let spaces = Spaces.spaceIDs(for: id)
        if spaces.isEmpty { return true }
        let current = Set(Spaces.all().values.filter(\.isCurrent).map(\.id))
        let onScreen = (entry[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
        return !onScreen && spaces.contains(where: current.contains)
    }
}
