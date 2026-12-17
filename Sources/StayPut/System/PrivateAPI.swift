import AppKit
import ApplicationServices

// Undocumented macOS calls. Each one is looked up at runtime, so if Apple removes it the
// app keeps working with that feature turned off instead of failing to launch.

private func lookup<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as _: T.Type) -> T? {
    guard let p = dlsym(handle, name) else { return nil }
    return unsafeBitCast(p, to: T.self)
}

private let anyImage = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
private let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

// MARK: - Spaces (read only)

struct SpaceInfo: Equatable {
    let id: UInt64
    let label: String
    let isCurrent: Bool
    /// Display index then Space index, for sorting sections like Mission Control.
    let order: Int
}

enum Spaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let mainConnection = lookup(skyLight, "SLSMainConnectionID", as: MainConnection.self)
    private static let copyManaged = lookup(skyLight, "SLSCopyManagedDisplaySpaces", as: CopyManagedDisplaySpaces.self)
    private static let copyForWindows = lookup(skyLight, "SLSCopySpacesForWindows", as: CopySpacesForWindows.self)

    static var isAvailable: Bool { mainConnection != nil && copyManaged != nil && copyForWindows != nil }

    /// Every Space on every display, keyed by Space id.
    static func all() -> [UInt64: SpaceInfo] {
        guard let mainConnection, let copyManaged,
              let displays = copyManaged(mainConnection())?.takeRetainedValue() as? [[String: Any]] else { return [:] }
        var out: [UInt64: SpaceInfo] = [:]
        for (d, display) in displays.enumerated() {
            let current = ((display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.uint64Value
            var desktop = 0
            for (s, space) in ((display["Spaces"] as? [[String: Any]]) ?? []).enumerated() {
                guard let id = (space["ManagedSpaceID"] as? NSNumber)?.uint64Value else { continue }
                let isDesktop = ((space["type"] as? NSNumber)?.intValue ?? 0) == 0
                if isDesktop { desktop += 1 }
                let name = isDesktop ? "Desktop \(desktop)" : "Full screen"
                let label = displays.count > 1 ? "Display \(d + 1) · \(name)" : name
                out[id] = SpaceInfo(id: id, label: label, isCurrent: id == current, order: d * 1000 + s)
            }
        }
        return out
    }

    static func spaceIDs(for window: CGWindowID) -> [UInt64] {
        guard let mainConnection, let copyForWindows else { return [] }
        let ids = [NSNumber(value: window)] as CFArray
        return (copyForWindows(mainConnection(), 0x7, ids)?.takeRetainedValue() as? [NSNumber])?.map(\.uint64Value) ?? []
    }
}

// MARK: - Accessibility helpers

enum AXPrivate {
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias CreateWithRemoteToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?

    private static let getWindow = lookup(anyImage, "_AXUIElementGetWindow", as: GetWindow.self)
    private static let createWithToken = lookup(anyImage, "_AXUIElementCreateWithRemoteToken", as: CreateWithRemoteToken.self)

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let getWindow else { return nil }
        var id: CGWindowID = 0
        return getWindow(element, &id) == .success && id != 0 ? id : nil
    }

    /// The Accessibility API only lists windows on the current Space. Windows on other Spaces
    /// can still be reached by building element handles directly from a (pid, element id)
    /// token. This is the technique AltTab uses.
    static func elementsByToken(pid: pid_t, range: Range<UInt64>) -> [(elementID: UInt64, element: AXUIElement)] {
        guard let createWithToken else { return [] }
        var token = Data(count: 20)
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636F_636F)) { Data($0) }) // "coco"
        var out: [(elementID: UInt64, element: AXUIElement)] = []
        for elementID in range {
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: elementID) { Data($0) })
            if let el = createWithToken(token as CFData)?.takeRetainedValue() { out.append((elementID, el)) }
        }
        return out
    }
}

// MARK: - Focusing a specific window (also across Spaces)

/// Brings one exact window to the front, switching Space if needed.
/// Technique from yabai (MIT licence): make the process frontmost for that window id,
/// then send the window-server "make key window" event records.
enum WindowFocus {
    private typealias GetProcessForPID = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFrontProcess = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, CGWindowID, UInt32) -> CGError
    private typealias PostEventRecord = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> CGError

    private static let getPSN = lookup(anyImage, "GetProcessForPID", as: GetProcessForPID.self)
    private static let setFront = lookup(skyLight, "_SLPSSetFrontProcessWithOptions", as: SetFrontProcess.self)
    private static let postEvent = lookup(skyLight, "SLPSPostEventRecordTo", as: PostEventRecord.self)

    /// Returns false if the private calls are unavailable, so the caller can fall back.
    @discardableResult
    static func focus(pid: pid_t, window: CGWindowID) -> Bool {
        guard let getPSN, let setFront, let postEvent else { return false }
        var psn = ProcessSerialNumber()
        guard getPSN(pid, &psn) == noErr else { return false }
        guard setFront(&psn, window, 0x200 /* user generated */) == .success else { return false }

        var bytes = [UInt8](repeating: 0, count: 0xF8)
        bytes[0x04] = 0xF8
        bytes[0x3A] = 0x10
        withUnsafeBytes(of: window) { raw in
            for (i, b) in raw.enumerated() { bytes[0x3C + i] = b }
        }
        for i in 0x20..<0x30 { bytes[i] = 0xFF }
        bytes[0x08] = 0x01
        _ = bytes.withUnsafeMutableBufferPointer { postEvent(&psn, $0.baseAddress!) }
        bytes[0x08] = 0x02
        _ = bytes.withUnsafeMutableBufferPointer { postEvent(&psn, $0.baseAddress!) }
        return true
    }
}
