import AppKit
import TidyCore
import SwiftUI

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
AppSettings.registerDefaults()

let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--snapshot"), i + 1 < arguments.count {
    // Developer check: builds the overlay off screen and saves it as a PNG. Shows nothing,
    // closes nothing. Usage: Tidy --snapshot overlay.png
    let path = arguments[i + 1]
    Task { @MainActor in
        exit(await DevSnapshot.run(to: URL(fileURLWithPath: path)))
    }
    app.run()
} else if arguments.contains("--self-test") {
    // Developer check: closes and switches to windows titled "Tidy Test N" only
    // (open them with scripts/testwindows). Never touches any other window.
    Task { @MainActor in exit(await DevSelfTest.run()) }
    app.run()
} else if let i = arguments.firstIndex(of: "--settings-snapshot"), i + 1 < arguments.count {
    // Developer check: renders the Settings page off screen to a PNG.
    let path = arguments[i + 1]
    Task { @MainActor in
        let center = ShortcutCenter {}
        let view = SettingsWindow.renderView(shortcuts: center)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(400))
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        exit(0)
    }
    app.run()
} else if arguments.contains("--why-unclosable") {
    // Developer check: explains, per window, why the close button would be disabled. Read only.
    Task { @MainActor in exit(await DevWhyUnclosable.run()) }
    app.run()
} else if arguments.contains("--click-test") {
    // Developer check: shows the overlay with only the "Tidy Test N" windows and clicks it.
    Task { @MainActor in exit(await DevClickTest.run()) }
    app.run()
} else {
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.run()
}

@MainActor
enum DevSnapshot {
    static func run(to url: URL) async -> Int32 {
        print("Accessibility: \(Permissions.accessibility)  Screen Recording: \(Permissions.screenRecording)  Spaces API: \(Spaces.isAvailable)")
        let ax = AXWindows()
        let sections: [WindowSection]
        do {
            sections = try await WindowCatalog.snapshot(ax: ax)
        } catch {
            print("Window list failed: \(error.localizedDescription)")
            return 1
        }
        for s in sections {
            print("\(s.title)\(s.isCurrent ? " (current)" : ""): \(s.windows.count) — " + s.windows.map { "\($0.appName)" }.joined(separator: ", "))
        }

        let size = NSScreen.main?.frame.size ?? CGSize(width: 1728, height: 1117)
        let model = OverlayModel(sections: sections, screenSize: size, ax: ax, cachedThumbnails: [:])
        let thumbs = Thumbnails()
        let t0 = Date()
        model.start(thumbnails: thumbs)
        // Wait for thumbnails and Accessibility lookups to settle.
        let total = model.windows.count
        while (model.thumbnails.count < total || model.isResolving), Date().timeIntervalSince(t0) < 30 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        print("Windows: \(total)  thumbnails: \(model.thumbnails.count)  closable: \(model.routes.values.filter { $0 != .blocked }.count)  load time: \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        if let first = model.board.layout.tiles.first { model.select(first.id) }

        let view = NSHostingView(rootView: OverlayView(model: model, liveBlur: false))
        view.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 1 }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return 1 }
        do {
            try png.write(to: url)
            print("Saved \(url.path)")
            return 0
        } catch {
            print("Save failed: \(error.localizedDescription)")
            return 1
        }
    }
}

@MainActor
enum DevSelfTest {
    static func run() async -> Int32 {
        let ax = AXWindows()
        guard let all = try? await WindowCatalog.snapshot(ax: ax) else { print("window list failed"); return 1 }
        let tests = all.flatMap(\.windows).filter { $0.title.hasPrefix("Tidy Test") }.sorted { $0.title < $1.title }
        print("test windows: \(tests.map(\.title))")
        guard tests.count >= 2 else { print("open scripts/testwindows first"); return 1 }
        let section = WindowSection(title: "Test", isCurrent: true, windows: tests)
        let model = OverlayModel(sections: [section], screenSize: CGSize(width: 1600, height: 1000), ax: ax, cachedThumbnails: [:])
        model.start(thumbnails: Thumbnails())
        while model.isResolving { try? await Task.sleep(for: .milliseconds(50)) }
        for w in tests { print("  \(w.title): AX element \(ax.element(for: w.id) != nil), route \(String(describing: model.routes[w.id]))") }

        let victim = tests[0]
        model.close(victim.id)
        try? await Task.sleep(for: .milliseconds(2500))
        print("close \(victim.title): status \(String(describing: model.board.status(of: victim.id))), still exists \(WindowCatalog.exists(victim.id))")

        let target = tests[1]
        let before = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        model.activate(target.id)
        try? await Task.sleep(for: .milliseconds(800))
        let front = NSWorkspace.shared.frontmostApplication
        var focusedTitle = "?"
        if let front {
            let appEl = AXUIElementCreateApplication(front.processIdentifier)
            if let win = AXWindows.attr(appEl, kAXFocusedWindowAttribute) {
                focusedTitle = (AXWindows.attr(win as! AXUIElement, kAXTitleAttribute) as? String) ?? "?"
            }
        }
        print("switch to \(target.title): frontmost before \(before), after \(front?.localizedName ?? "?"), focused window \(focusedTitle)")
        return 0
    }
}

@MainActor
enum DevClickTest {
    /// Drives the real overlay with synthetic mouse and key events against the three
    /// "Tidy Test N" windows only:
    ///   1. × on a window treated as unreachable  -> ⌘W fallback closes it, overview stays open
    ///   2. Delete on the selected tile            -> normal close button
    ///   3. Q then Return                          -> quit confirmation, the test app quits
    static func run() async -> Int32 {
        AppSettings.registerDefaults()
        AppSettings.confirmQuit = true
        let controller = OverlayController()
        controller.windowFilter = { $0.title.hasPrefix("Tidy Test") }
        guard let found = try? await WindowCatalog.snapshot(ax: AXWindows()) else { return 1 }
        let ids = Dictionary(found.flatMap(\.windows).filter { $0.title.hasPrefix("Tidy Test") }.map { ($0.title, $0.id) },
                             uniquingKeysWith: { a, _ in a })
        guard let testPid = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "TestWindows" })?.processIdentifier,
              let front = KeystrokeClose.frontWindow(of: testPid), ids.values.contains(front) else {
            print("open the three test windows first"); return 1
        }
        // The ⌘W fallback is meant for the app's front window, so test it on that one.
        let id1 = front
        let others = ids.values.filter { $0 != front }.sorted()
        let id2 = others[0], id3 = others[1]
        controller.debugAX.simulateUnreachable = [id1]

        let savedMouse = CGEvent(source: nil)?.location ?? .zero
        defer { CGWarpMouseCursorPosition(savedMouse) }

        await controller.show()
        guard let model = controller.currentModel, let screen = controller.currentScreen,
              let t1 = model.board.layout.tile(id1), let t2 = model.board.layout.tile(id2),
              let t3 = model.board.layout.tile(id3) else { print("overlay did not open"); return 1 }
        for _ in 0..<50 where model.isResolving { try? await Task.sleep(for: .milliseconds(100)) }
        print("routes: 1=\(String(describing: model.routes[id1])) 2=\(String(describing: model.routes[id2])) 3=\(String(describing: model.routes[id3]))")

        let primaryHeight = NSScreen.screens[0].frame.height
        func global(_ p: CGPoint) -> CGPoint {
            CGPoint(x: screen.frame.minX + p.x, y: primaryHeight - (screen.frame.maxY - (model.topInset + p.y)))
        }
        func move(_ t: PlacedTile) {
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: global(CGPoint(x: t.frame.midX, y: t.frame.midY)), mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        func click(_ p: CGPoint) {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: global(p), mouseButton: .left)?.post(tap: .cghidEventTap)
            }
        }
        func key(_ code: CGKeyCode) {
            // Sent to Tidy only, so a stray keypress can never land in another app.
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.postToPid(getpid()) }
        }
        func state(_ id: CGWindowID) -> String { String(describing: model.board.status(of: id)).replacingOccurrences(of: "Optional(TidyCore.TileStatus.", with: "").replacingOccurrences(of: ")", with: "") }

        // 1. ⌘W fallback
        move(t1)
        try? await Task.sleep(for: .milliseconds(400))
        click(CGPoint(x: t1.frame.minX + 7, y: t1.frame.minY + 3))
        try? await Task.sleep(for: .milliseconds(3000))
        print("1. ⌘W fallback: tile \(state(id1)), window exists \(WindowCatalog.exists(id1)), overview open \(controller.isVisible), overview has keyboard \(NSApp.keyWindow != nil)")

        // 2. keyboard close through the normal close button
        move(t2)
        try? await Task.sleep(for: .milliseconds(400))
        key(51)
        try? await Task.sleep(for: .milliseconds(2000))
        print("2. Delete key: tile \(state(id2)), window exists \(WindowCatalog.exists(id2))")

        // 3. quit the app
        move(t3)
        try? await Task.sleep(for: .milliseconds(400))
        key(12)
        try? await Task.sleep(for: .milliseconds(400))
        print("3. Q: confirmation shown \(model.pendingQuit != nil) (\(model.pendingQuit?.appName ?? "-"), \(model.pendingQuit?.windowCount ?? 0) windows)")
        key(36)
        try? await Task.sleep(for: .milliseconds(2500))
        let stillRunning = NSWorkspace.shared.runningApplications.contains { $0.localizedName == "TestWindows" }
        print("   Return: tile \(state(id3)), test app still running \(stillRunning)")
        print("layout unchanged: \(model.board.layout.tile(id3) == t3)")
        controller.hide()
        return 0
    }
}

@MainActor
enum DevWhyUnclosable {
    static func run() async -> Int32 {
        let ax = AXWindows()
        guard let sections = try? await WindowCatalog.snapshot(ax: ax) else { return 1 }
        let windows = sections.flatMap { s in s.windows.map { (s.title, $0) } }
        let listed = Set(windows.map(\.1.id).filter { ax.element(for: $0) != nil })
        for (pid, ws) in Dictionary(grouping: windows.map(\.1), by: \.pid) {
            ax.resolve(pid: pid, windows: Set(ws.map(\.id)))
        }
        for (space, w) in windows {
            let reason: String
            if let el = ax.element(for: w.id) {
                if let raw = AXWindows.attr(el, kAXCloseButtonAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
                    let enabled = (AXWindows.attr(raw as! AXUIElement, kAXEnabledAttribute) as? Bool) ?? true
                    reason = enabled ? "OK" : "app has disabled its close button"
                } else {
                    let sub = AXWindows.attr(el, kAXSubroleAttribute) as? String ?? "?"
                    reason = "window has no close button (subrole \(sub))"
                }
            } else {
                reason = "app doesn't expose this window to Accessibility"
            }
            let how = listed.contains(w.id) ? "listed" : (ax.element(for: w.id) != nil ? "token" : "-")
            print("\(space.padding(toLength: 22, withPad: " ", startingAt: 0)) \(w.appName.prefix(20).padding(toLength: 20, withPad: " ", startingAt: 0)) \(w.displayTitle.prefix(34).padding(toLength: 34, withPad: " ", startingAt: 0)) \(how.padding(toLength: 6, withPad: " ", startingAt: 0)) \(reason)")
        }
        return 0
    }
}
