import AppKit
import TidyCore
import SwiftUI

struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    /// Off for snapshots, which cannot render the live blur.
    var liveBlur = true

    var body: some View {
        ZStack(alignment: .top) {
            if liveBlur {
                BackdropBlur()
            } else {
                Color(white: 0.12)
            }
            Color.black.opacity(0.3)
                .contentShape(Rectangle())
                .onTapGesture { model.dismiss() }

            VStack(spacing: 0) {
                HeaderBar(model: model)
                    .frame(height: model.topInset)
                if model.board.layout.tiles.isEmpty {
                    Spacer()
                    Text("No windows open").font(.title2).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                } else {
                    ScrollView(.vertical) { grid }
                        .scrollIndicators(.automatic)
                }
            }

            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color(white: 0.18), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.2)))
                        .padding(.bottom, 40)
                }
                .transition(.opacity)
            }

            if let request = model.pendingQuit {
                QuitConfirmation(model: model, request: request)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.toast)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var grid: some View {
        let layout = model.board.layout
        return ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { model.dismiss() }

            ForEach(Array(layout.sections.enumerated()), id: \.offset) { _, section in
                Text(section.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: section.headerFrame.width, height: section.headerFrame.height, alignment: .leading)
                    .position(x: section.headerFrame.midX, y: section.headerFrame.midY)
            }

            ForEach(layout.tiles, id: \.id) { tile in
                if let window = model.windows[tile.id] {
                    TileView(
                        window: window,
                        size: tile.frame.size,
                        status: model.board.status(of: tile.id) ?? .open,
                        thumbnail: model.thumbnails[tile.id],
                        isSelected: model.board.selection == tile.id,
                        route: model.routes[tile.id],
                        fallbackEnabled: model.keystrokeFallback,
                        note: model.notes[tile.id],
                        onHover: { inside in
                            if inside { model.select(tile.id) }
                        },
                        onActivate: { model.activate(tile.id) },
                        onClose: { model.close(tile.id) },
                        onQuit: { model.requestQuit(tile.id) }
                    )
                    .frame(width: tile.frame.width, height: tile.frame.height)
                    .position(x: tile.frame.midX, y: tile.frame.midY)
                }
            }
        }
        .frame(width: layout.contentSize.width, height: layout.contentSize.height)
    }
}

private struct HeaderBar: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        HStack(spacing: 16) {
            if model.topBar != .none {
                Text(summary).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            if !model.accessibilityOn {
                Button {
                    model.dismiss()
                    Permissions.openAccessibilitySettings()
                } label: {
                    Label("Accessibility is off, so closing and switching can't work. Turn it on…",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.orange, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if model.topBar == .countAndHints {
                Text("click: switch   ·   × / ⌫: close   ·   Q: quit app   ·   right-click: more   ·   esc: done")
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 14)
    }

    private var summary: String {
        let open = model.board.openCount
        let closed = model.board.closedCount
        var s = "\(open) window\(open == 1 ? "" : "s")"
        if closed > 0 { s += " · \(closed) closed" }
        return s
    }
}

struct TileView: View {
    let window: WindowInfo
    let size: CGSize
    let status: TileStatus
    let thumbnail: NSImage?
    let isSelected: Bool
    /// nil while still being looked up; the × works meanwhile and resolves on click.
    let route: CloseRoute?
    /// Whether the ⌘W fallback is turned on in Settings.
    let fallbackEnabled: Bool
    let note: String?
    let onHover: (Bool) -> Void
    let onActivate: () -> Void
    let onClose: () -> Void
    let onQuit: () -> Void

    private let corner: CGFloat = 10

    var body: some View {
        ZStack {
            if status == .closed {
                // Keep the slot, show a faint outline so it's clear something was here.
                RoundedRectangle(cornerRadius: corner)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                    .foregroundStyle(.white.opacity(0.18))
                    .transition(.opacity)
            } else {
                card
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: status)
        .animation(.easeOut(duration: 0.12), value: isSelected)
    }

    private var card: some View {
        ZStack(alignment: .topLeading) {
            preview
                .frame(width: size.width, height: size.height)
                .overlay {
                    RoundedRectangle(cornerRadius: corner)
                        .strokeBorder(borderColor, lineWidth: isSelected || status == .needsAttention ? 3 : 0.5)
                }
                .overlay(alignment: .bottomLeading) { appBadge }
                .overlay { statusOverlay }
                .shadow(color: .black.opacity(0.45), radius: isSelected ? 18 : 10, y: 6)
                .scaleEffect(isSelected ? 1.03 : 1)

            if (isSelected && status != .closing) || status == .needsAttention {
                CloseButton(route: route, fallbackEnabled: fallbackEnabled, action: onClose)
                    .offset(x: -10, y: -10)
            }

            Text(window.displayTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1 : 0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: size.width)
                .offset(y: size.height + 10)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.option) { onClose() } else { onActivate() }
        }
        .help(helpText)
        .contextMenu {
            Button("Switch to Window", action: onActivate)
            Button(route == .keystroke && fallbackEnabled ? "Close Window (sends ⌘W)" : "Close Window", action: onClose)
                .disabled(route == .blocked || (route == .keystroke && !fallbackEnabled) || status == .closing)
            Divider()
            Button("Quit \(window.appName)", action: onQuit)
        }
    }

    @ViewBuilder private var preview: some View {
        if let thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: corner))
                .frame(width: size.width, height: size.height)
        } else {
            RoundedRectangle(cornerRadius: corner)
                .fill(.white.opacity(0.08))
                .overlay {
                    if let icon = window.icon {
                        Image(nsImage: icon).resizable().frame(width: 56, height: 56).opacity(0.8)
                    }
                }
        }
    }

    @ViewBuilder private var appBadge: some View {
        if let icon = window.icon, thumbnail != nil {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 30, height: 30)
                .shadow(radius: 3)
                .offset(x: 8, y: 12)
        }
    }

    @ViewBuilder private var statusOverlay: some View {
        switch status {
        case .closing:
            ZStack {
                RoundedRectangle(cornerRadius: corner).fill(.black.opacity(0.45))
                ProgressView().controlSize(.small)
            }
        case .needsAttention:
            VStack {
                Spacer()
                Text("\(window.appName) is waiting. Click to answer.")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.orange, in: Capsule())
                    .foregroundStyle(.black)
                    .padding(8)
            }
        default:
            if let note {
                VStack {
                    Spacer()
                    Text(note)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(8)
                }
            }
        }
    }

    private var helpText: String {
        switch route {
        case .keystroke where fallbackEnabled: "\(window.displayTitle)\n\(window.appName) hides this window from other apps, so × brings it forward and presses ⌘W."
        case .keystroke: "\(window.displayTitle)\n\(window.appName) hides this window's close button. Turn on the ⌘W option in Tidy Settings to close it from here."
        case .blocked: "\(window.displayTitle)\n\(window.appName) has turned off this window's close button."
        default: window.displayTitle
        }
    }

    private var borderColor: Color {
        if status == .needsAttention { return .orange }
        return isSelected ? .white.opacity(0.9) : .white.opacity(0.15)
    }
}

private struct CloseButton: View {
    let route: CloseRoute?
    let fallbackEnabled: Bool
    let action: () -> Void

    private var enabled: Bool { route != .blocked && !(route == .keystroke && !fallbackEnabled) }

    var body: some View {
        Button(action: action) {
            Group {
                if route == .keystroke && fallbackEnabled {
                    Text("⌘W").font(.system(size: 10, weight: .bold)).frame(width: 34, height: 26)
                        .background(Capsule().fill(Color(red: 0.25, green: 0.22, blue: 0.12)))
                        .overlay(Capsule().strokeBorder(.yellow.opacity(0.6), lineWidth: 1))
                } else {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26)
                        .background(Circle().fill(enabled ? Color(white: 0.2) : Color(white: 0.35)))
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                }
            }
            .foregroundStyle(.white)
            .shadow(radius: 3)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

private struct QuitConfirmation: View {
    @ObservedObject var model: OverlayModel
    let request: QuitRequest

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture { model.cancelQuit() }
            VStack(alignment: .leading, spacing: 14) {
                Text("Quit \(request.appName)?")
                    .font(.system(size: 17, weight: .semibold))
                Text("This closes its \(request.windowCount) window\(request.windowCount == 1 ? "" : "s"). \(request.appName) will still ask about anything unsaved.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Don't ask again", isOn: $model.quitDontAskAgain)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                HStack {
                    Spacer()
                    Button("Cancel") { model.cancelQuit() }
                        .keyboardShortcut(.cancelAction)
                    Button("Quit \(request.appName)") { model.confirmQuit() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .foregroundStyle(.white)
            .padding(22)
            .frame(width: 380)
            .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.15)))
            .shadow(radius: 30)
        }
    }
}

private struct BackdropBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
