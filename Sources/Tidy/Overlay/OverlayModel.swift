import AppKit
import TidyCore

struct QuitRequest: Equatable {
    let pid: pid_t
    let appName: String
    let windowCount: Int
}

/// One open overlay session. The layout is fixed for the whole session; only tile
/// statuses change, so closing windows (or quitting apps) never moves the remaining tiles.
@MainActor
final class OverlayModel: ObservableObject {
    @Published private(set) var board: TileBoard
    @Published private(set) var thumbnails: [CGWindowID: NSImage]
    /// How each window will be closed. Missing while still being looked up.
    @Published private(set) var routes: [CGWindowID: CloseRoute] = [:]
    /// A short message shown on a tile, e.g. why it could not be closed.
    @Published private(set) var notes: [CGWindowID: String] = [:]
    @Published private(set) var isResolving = true
    @Published private(set) var toast: String?
    @Published var pendingQuit: QuitRequest?
    @Published var quitDontAskAgain = false
    /// Without Accessibility we can show windows but not close or switch to them.
    let accessibilityOn = AXWindows.isTrusted
    let topBar = AppSettings.topBar
    let keystrokeFallback = AppSettings.keystrokeFallback
    /// Space above the grid: room for the top bar, or for the Accessibility warning.
    let topInset: CGFloat

    let sections: [WindowSection]
    let windows: [CGWindowID: WindowInfo]

    var onDismiss: () -> Void = {}
    /// Brings the window forward and sends ⌘W. Provided by the controller, which owns the panel.
    var onKeystrokeClose: (WindowInfo) async -> Bool = { _ in false }
    private let ax: AXWindows
    /// ⌘W closes need the keyboard focus, so they run one at a time.
    private var keystrokeQueue: Task<Bool, Never>?

    init(sections: [WindowSection], screenSize: CGSize, ax: AXWindows, cachedThumbnails: [CGWindowID: NSImage]) {
        self.sections = sections
        self.ax = ax
        var all: [CGWindowID: WindowInfo] = [:]
        for w in sections.flatMap(\.windows) { all[w.id] = w }
        self.windows = all
        self.thumbnails = cachedThumbnails.filter { all[$0.key] != nil }
        self.topInset = (AppSettings.topBar == .none && AXWindows.isTrusted) ? 12 : 56

        let layout = LayoutEngine.layout(
            sections.map { s in
                LayoutSectionInput(
                    title: s.isCurrent ? "\(s.title)  ·  current" : s.title,
                    items: s.windows.map { LayoutItem(id: $0.id, size: $0.frame.size) }
                )
            },
            in: CGSize(width: screenSize.width, height: screenSize.height - topInset)
        )
        self.board = TileBoard(layout: layout)
    }

    // MARK: Loading

    func start(thumbnails service: Thumbnails) {
        let maxWidth = min(900, max(320, board.layout.rowHeight * 2.4))
        let list = Array(windows.values)
        Task { [weak self] in
            await service.capture(list, maxWidth: maxWidth) { id, image in
                self?.thumbnails[id] = image
            }
        }

        let targets = list.map { (pid: $0.pid, id: $0.id) }
        let ax = self.ax
        Task.detached(priority: .userInitiated) { [self] in
            let byPid = Dictionary(grouping: targets, by: \.pid)
            await withTaskGroup(of: [(CGWindowID, CloseRoute)].self) { group in
                for (pid, items) in byPid {
                    group.addTask {
                        let ids = Set(items.map(\.id))
                        ax.resolve(pid: pid, windows: ids)
                        return ids.map { ($0, ax.route($0)) }
                    }
                }
                for await found in group { await setRoutes(found) }
            }
            await finishResolving()
        }
    }

    private func setRoutes(_ found: [(CGWindowID, CloseRoute)]) {
        for (id, route) in found { routes[id] = route }
    }

    private func finishResolving() { isResolving = false }

    // MARK: Selection

    func select(_ id: CGWindowID?) {
        if board.selection != id { board.select(id) }
    }

    func move(_ direction: MoveDirection) {
        board.moveSelection(direction)
    }

    func dismiss() { onDismiss() }

    func closeSelected() {
        if let id = board.selection { close(id) }
    }

    func activateSelected() {
        if let id = board.selection { activate(id) }
    }

    func quitSelected() {
        if let id = board.selection { requestQuit(id) }
    }

    // MARK: Closing one window

    func close(_ id: CGWindowID) {
        guard let status = board.status(of: id), status == .open || status == .needsAttention,
              let window = windows[id] else { return }
        Log.write("close requested: \(window.appName) [\(id)]")
        board.setStatus(.closing, for: id)
        notes[id] = nil
        let ax = self.ax

        Task { [self] in
            var route = await Task.detached(priority: .userInitiated) { () -> CloseRoute in
                if ax.element(for: id) == nil { ax.resolve(pid: window.pid, windows: [id]) }
                return ax.route(id)
            }.value
            routes[id] = route

            if route == .button {
                let pressed = await Task.detached(priority: .userInitiated) { ax.close(id) }.value
                Log.write("close button press for [\(id)]: \(pressed ? "ok" : "failed")")
                if !pressed { route = .keystroke }
            }

            switch route {
            case .blocked:
                Log.write("close blocked by app: [\(id)]")
                board.setStatus(.open, for: id)
                notes[id] = "\(window.appName) doesn't allow closing this window."
                return
            case .keystroke where !keystrokeFallback:
                board.setStatus(.open, for: id)
                notes[id] = "\(window.appName) hides this close button. Click to switch to it."
                return
            case .keystroke:
                Log.write("close via ⌘W: \(window.appName) [\(id)]")
                guard await enqueueKeystrokeClose(window) else {
                    Log.write("⌘W fallback could not bring [\(id)] forward")
                    board.setStatus(.open, for: id)
                    notes[id] = "Couldn't close it from here. Click to switch to it."
                    return
                }
            case .button:
                break
            }

            // If the window is still there after ~2 s the app is probably asking something
            // ("Save changes?"), so flag the tile.
            if await waitUntilGone(id, wasMinimized: window.isMinimized, seconds: 2) {
                ax.forget(id)
                board.setStatus(.closed, for: id)
            } else {
                board.setStatus(.needsAttention, for: id)
            }
        }
    }

    private func enqueueKeystrokeClose(_ window: WindowInfo) async -> Bool {
        let previous = keystrokeQueue
        let action = onKeystrokeClose
        let task = Task { () -> Bool in
            _ = await previous?.value
            return await action(window)
        }
        keystrokeQueue = task
        return await task.value
    }

    private func waitUntilGone(_ id: CGWindowID, wasMinimized: Bool, seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(125))
            if WindowCatalog.isGone(id, wasMinimized: wasMinimized, ax: ax) { return true }
        }
        return false
    }

    // MARK: Quitting an app

    func requestQuit(_ id: CGWindowID) {
        guard let window = windows[id], board.status(of: id) != .closed else { return }
        let count = windows.values.filter { $0.pid == window.pid && board.status(of: $0.id) != .closed }.count
        let request = QuitRequest(pid: window.pid, appName: window.appName, windowCount: count)
        if !AppSettings.confirmQuit {
            performQuit(request)
        } else {
            quitDontAskAgain = false
            pendingQuit = request
        }
    }

    func confirmQuit() {
        guard let request = pendingQuit else { return }
        pendingQuit = nil
        if quitDontAskAgain { AppSettings.confirmQuit = false }
        performQuit(request)
    }

    func cancelQuit() { pendingQuit = nil }

    private func performQuit(_ request: QuitRequest) {
        guard let app = NSRunningApplication(processIdentifier: request.pid) else { return }
        let ids = windows.values.filter { $0.pid == request.pid && board.status(of: $0.id) != .closed }.map(\.id)
        Log.write("quit requested: \(request.appName) (\(ids.count) windows)")
        for id in ids { board.setStatus(.closing, for: id) }

        // Asks the app to quit like ⌘Q would; it can still ask about unsaved work. Never forced.
        guard app.terminate() else {
            for id in ids { board.setStatus(.open, for: id) }
            showToast("\(request.appName) can't be quit from here.")
            return
        }

        Task { [self] in
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline, !app.isTerminated {
                try? await Task.sleep(for: .milliseconds(125))
                for id in ids where board.status(of: id) == .closing
                    && WindowCatalog.isGone(id, wasMinimized: windows[id]?.isMinimized ?? false, ax: ax) {
                    board.setStatus(.closed, for: id)
                }
            }
            if app.isTerminated {
                for id in ids {
                    ax.forget(id)
                    board.setStatus(.closed, for: id)
                }
                return
            }
            let left = ids.filter { board.status(of: $0) == .closing }
            for id in left { board.setStatus(.open, for: id) }
            if !left.isEmpty {
                showToast("\(request.appName) didn't quit. It may be asking about unsaved work; press Esc to see it.")
            }
        }
    }

    private func showToast(_ message: String) {
        toast = message
        Task { [self] in
            try? await Task.sleep(for: .seconds(4))
            if toast == message { toast = nil }
        }
    }

    // MARK: Switching

    /// Switches to the window (and its Space) and closes the overlay.
    func activate(_ id: CGWindowID) {
        Log.write("switch requested: \(windows[id]?.appName ?? "?") [\(id)]")
        guard let w = windows[id], board.status(of: id) != .closed else { return }
        onDismiss()
        if w.isMinimized { ax.raise(id) }
        if !accessibilityOn || !WindowFocus.focus(pid: w.pid, window: id) {
            NSRunningApplication(processIdentifier: w.pid)?.activate()
        }
        ax.raise(id)
    }

    // MARK: Keyboard

    /// Returns true when the key was handled.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if pendingQuit != nil {
            switch Int(event.keyCode) {
            case 36, 76: confirmQuit() // return, enter
            case 53: cancelQuit() // esc
            default: break
            }
            return true
        }
        switch Int(event.keyCode) {
        case 53: dismiss() // esc
        case 123: move(.left)
        case 124: move(.right)
        case 125: move(.down)
        case 126: move(.up)
        case 36, 76: activateSelected() // return, enter
        case 51, 117: closeSelected() // delete, forward delete
        case 13: closeSelected() // w or ⌘W
        case 12 where flags.contains(.command): break // swallow ⌘Q so it doesn't quit Tidy
        case 12: quitSelected() // q
        default: return false
        }
        return true
    }
}
