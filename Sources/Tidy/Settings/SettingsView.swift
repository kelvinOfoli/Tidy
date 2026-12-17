import AppKit
import ServiceManagement
import SwiftUI
import TidyCore

@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    private let shortcuts: ShortcutCenter

    init(shortcuts: ShortcutCenter) {
        self.shortcuts = shortcuts
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Tidy Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(shortcuts: shortcuts))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// For the off-screen snapshot check.
    static func renderView(shortcuts: ShortcutCenter) -> NSView {
        let v = NSHostingView(rootView: SettingsView(shortcuts: shortcuts))
        v.frame = NSRect(x: 0, y: 0, width: 520, height: 1100)
        return v
    }
}

struct SettingsView: View {
    @ObservedObject var shortcuts: ShortcutCenter
    @AppStorage(AppSettings.Key.topBar) private var topBar = TopBarStyle.none.rawValue
    @AppStorage(AppSettings.Key.desktopScope) private var desktopScope = DesktopScope.all.rawValue
    @AppStorage(AppSettings.Key.showMinimised) private var showMinimised = true
    @AppStorage(AppSettings.Key.confirmQuit) private var confirmQuit = true
    @AppStorage(AppSettings.Key.keystrokeFallback) private var keystrokeFallback = true
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var accessibility = Permissions.accessibility
    @State private var screenRecording = Permissions.screenRecording
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("General") {
                LabeledContent("Open the overview with") {
                    ShortcutRecorder(shortcuts: shortcuts)
                }
                Toggle("Open Tidy when you log in", isOn: Binding(
                    get: { openAtLogin },
                    set: { setOpenAtLogin($0) }
                ))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Overview") {
                Picker("Top of the overview", selection: $topBar) {
                    ForEach(TopBarStyle.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Show windows from", selection: $desktopScope) {
                    ForEach(DesktopScope.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Show minimised windows", isOn: $showMinimised)
            }

            Section {
                Toggle("Ask before quitting an app", isOn: $confirmQuit)
                Toggle("Use ⌘W when an app hides a window's close button", isOn: $keystrokeFallback)
            } header: {
                Text("Closing")
            } footer: {
                Text("Some apps don't let other apps press their windows' close buttons. With this on, Tidy brings the window forward and presses ⌘W for you, but only when it is that app's front window.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Permissions") {
                PermissionRow(name: "Accessibility", purpose: "Close and switch windows",
                              granted: accessibility, open: Permissions.openAccessibilitySettings)
                PermissionRow(name: "Screen Recording", purpose: "Window thumbnails",
                              granted: screenRecording, open: Permissions.openScreenRecordingSettings)
            }

            Section("In the overview") {
                ShortcutHelpRow(keys: "Click", action: "Switch to the window")
                ShortcutHelpRow(keys: "×  or  ⌫  or  W", action: "Close the window")
                ShortcutHelpRow(keys: "⌥-click", action: "Close the window")
                ShortcutHelpRow(keys: "Q", action: "Quit the app")
                ShortcutHelpRow(keys: "Right-click", action: "More actions")
                ShortcutHelpRow(keys: "← → ↑ ↓", action: "Move between windows")
                ShortcutHelpRow(keys: "↩", action: "Switch to the selected window")
                ShortcutHelpRow(keys: "Esc", action: "Close the overview")
            }

            Section {
                HStack {
                    Text("Tidy \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Link("Source on GitHub", destination: URL(string: "https://github.com/kelvinOfoli/Tidy")!)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .onReceive(refresh) { _ in
            accessibility = Permissions.accessibility
            screenRecording = Permissions.screenRecording
        }
    }

    private func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change this: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct PermissionRow: View {
    let name: String
    let purpose: String
    let granted: Bool
    let open: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(purpose).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Text("On").foregroundStyle(.secondary)
            } else {
                Button("Turn On…", action: open)
            }
        }
    }
}

private struct ShortcutHelpRow: View {
    let keys: String
    let action: String

    var body: some View {
        LabeledContent(action) {
            Text(keys).font(.system(.body, design: .rounded)).foregroundStyle(.secondary)
        }
    }
}

/// Click, then press the new shortcut. Esc cancels.
private struct ShortcutRecorder: View {
    @ObservedObject var shortcuts: ShortcutCenter
    @StateObject private var recorder = Recorder()

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 8) {
                if shortcuts.shortcut != .default, !recorder.isRecording {
                    Button("Reset") { recorder.message = shortcuts.set(.default) }
                        .buttonStyle(.link)
                }
                Button {
                    recorder.isRecording ? recorder.stop(shortcuts) : recorder.start(shortcuts)
                } label: {
                    Text(recorder.isRecording ? "Type a shortcut…" : shortcuts.shortcut.displayString)
                        .frame(minWidth: 130)
                }
                .controlSize(.large)
            }
            if let message = recorder.message {
                Text(message).font(.caption).foregroundStyle(.orange)
            } else if !shortcuts.isRegistered, !recorder.isRecording {
                Text("Another app is using this shortcut. Pick a different one.").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    @MainActor
    final class Recorder: ObservableObject {
        @Published var isRecording = false
        @Published var message: String?
        private var monitor: Any?

        func start(_ shortcuts: ShortcutCenter) {
            message = nil
            shortcuts.suspend()
            isRecording = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if event.keyCode == 53, flags.isDisjoint(with: [.command, .option, .control, .shift]) {
                    self.stop(shortcuts)
                    return nil
                }
                let new = Shortcut(
                    keyCode: UInt32(event.keyCode),
                    modifiers: Shortcut.carbonModifiers(flags),
                    keyLabel: Shortcut.label(forKeyCode: UInt32(event.keyCode), characters: event.charactersIgnoringModifiers)
                )
                if !new.isValid {
                    self.message = "Add ⌘, ⌃ or ⌥ to the shortcut, or use a function key."
                    return nil
                }
                self.message = shortcuts.set(new)
                self.stop(shortcuts)
                return nil
            }
        }

        func stop(_ shortcuts: ShortcutCenter) {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            isRecording = false
            shortcuts.resume()
        }
    }
}
