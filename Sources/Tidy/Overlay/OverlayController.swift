import AppKit
import SwiftUI

/// A full-screen panel that can take the keyboard without making Tidy the active app,
/// so the app you were in stays active if you just press Esc.
final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class OverlayController {
    private var panel: OverlayPanel?
    private var model: OverlayModel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var isOpening = false
    /// True while a ⌘W fallback briefly hands the keyboard to another app.
    private var suppressAutoHide = false
    /// Limits the overlay to some windows. Used by the click test.
    var windowFilter: ((WindowInfo) -> Bool)?
    var currentModel: OverlayModel? { model }
    var currentScreen: NSScreen? { panel?.screen }
    var debugAX: AXWindows { ax }

    private let ax = AXWindows()
    private var prewarmTask: Task<Void, Never>?
    private var prewarmTimer: Timer?
    private let thumbnails = Thumbnails()

    var isVisible: Bool { panel != nil }

    func toggle() {
        if isVisible { hide() } else { Task { await show() } }
    }

    func show() async {
        guard !isOpening, panel == nil else { return }
        isOpening = true
        defer { isOpening = false }

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }

        var sections: [WindowSection]
        do {
            sections = try await WindowCatalog.snapshot(ax: ax)
            let scope = AppSettings.desktopScope, showMinimised = AppSettings.showMinimised
            sections = sections.filter { s in
                if s.isMinimised { return showMinimised }
                return scope == .all || s.isCurrent
            }
            if let windowFilter {
                sections = sections
                    .map { WindowSection(title: $0.title, isCurrent: $0.isCurrent, windows: $0.windows.filter(windowFilter), isMinimised: $0.isMinimised) }
                    .filter { !$0.windows.isEmpty }
            }
        } catch {
            Permissions.explainScreenRecording(error)
            return
        }

        let model = OverlayModel(sections: sections, screenSize: screen.frame.size, ax: ax,
                                 cachedThumbnails: thumbnails.cache)
        model.onDismiss = { [weak self] in self?.hide() }
        model.onKeystrokeClose = { [weak self] window in
            await self?.closeWithKeystroke(window) ?? false
        }

        let panel = OverlayPanel(screen: screen)
        panel.contentView = NSHostingView(rootView: OverlayView(model: model))
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }, completionHandler: nil)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model] event in
            guard let model else { return event }
            return model.handleKey(event) ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.suppressAutoHide else { return }
                self.hide()
            }
        }

        self.panel = panel
        self.model = model
        Log.write("overlay shown: \(model.windows.count) windows, key \(panel.isKeyWindow), app active \(NSApp.isActive), Accessibility \(AXWindows.isTrusted)")
        model.start(thumbnails: thumbnails)
    }

    /// Brings one window to the front underneath the overview, checks it really is the
    /// frontmost window of its app, sends ⌘W, then takes the keyboard back.
    private func closeWithKeystroke(_ window: WindowInfo) async -> Bool {
        guard let panel else { return false }
        suppressAutoHide = true
        defer {
            panel.makeKeyAndOrderFront(nil)
            suppressAutoHide = false
        }
        if !WindowFocus.focus(pid: window.pid, window: window.id) {
            NSRunningApplication(processIdentifier: window.pid)?.activate()
        }
        // Wait for the app (and Space, if it moved) to switch. Only send ⌘W once our window
        // is the one in front, so it can never close a different window.
        var ready = false
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(50))
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
               KeystrokeClose.frontWindow(of: window.pid) == window.id {
                ready = true
                break
            }
        }
        guard ready else {
            let front = NSWorkspace.shared.frontmostApplication
            Log.write("⌘W fallback: wanted pid \(window.pid) window \(window.id); frontmost app \(front?.localizedName ?? "?") (\(front?.processIdentifier ?? 0)), its front window \(String(describing: KeystrokeClose.frontWindow(of: window.pid)))")
            return false
        }
        try? await Task.sleep(for: .milliseconds(60))
        KeystrokeClose.sendCommandW(to: window.pid)
        try? await Task.sleep(for: .milliseconds(60))
        return true
    }

    /// Looks up close buttons in the background, so the overview opens with them ready.
    /// Runs now, every two minutes, and after each time the overview closes.
    func startPrewarming() {
        prewarm()
        prewarmTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prewarm() }
        }
    }

    private func prewarm() {
        guard prewarmTask == nil, panel == nil, AXWindows.isTrusted else { return }
        let ax = self.ax
        prewarmTask = Task { [weak self] in
            let start = Date()
            if let sections = try? await WindowCatalog.snapshot(ax: ax) {
                let targets = sections.flatMap(\.windows).map { (pid: $0.pid, id: $0.id) }
                await Task.detached(priority: .utility) {
                    await withTaskGroup(of: Void.self) { group in
                        for (pid, items) in Dictionary(grouping: targets, by: \.pid) {
                            group.addTask { ax.resolve(pid: pid, windows: Set(items.map(\.id))) }
                        }
                    }
                }.value
                let found = targets.filter { ax.element(for: $0.id) != nil }.count
                Log.write("prewarm: \(found)/\(targets.count) windows reachable in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            }
            self?.prewarmTask = nil
        }
    }

    func hide() {
        guard let panel else { return }
        Log.write("overlay hidden")
        defer { prewarm() }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        resignObserver = nil
        self.panel = nil
        model = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}
