// Opens three plain windows titled "StayPut Test 1..3" for trying close/switch/quit safely.
// Has a normal File › Close (⌘W) and Quit (⌘Q) menu so the ⌘W fallback can be tested.
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)

let mainMenu = NSMenu()
let appItem = NSMenuItem(); mainMenu.addItem(appItem)
let appMenu = NSMenu(); appItem.submenu = appMenu
appMenu.addItem(withTitle: "Quit TestWindows", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let fileItem = NSMenuItem(); mainMenu.addItem(fileItem)
let fileMenu = NSMenu(title: "File"); fileItem.submenu = fileMenu
fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
app.mainMenu = mainMenu

var windows: [NSWindow] = []
for i in 1...3 {
    let w = NSWindow(contentRect: NSRect(x: 200 + i * 60, y: 200 + i * 40, width: 420, height: 280),
                     styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.title = "StayPut Test \(i)"
    w.isReleasedWhenClosed = false
    let label = NSTextField(labelWithString: "Test window \(i)")
    label.font = .systemFont(ofSize: 28)
    label.frame = NSRect(x: 20, y: 120, width: 380, height: 40)
    w.contentView?.addSubview(label)
    w.orderFront(nil)
    windows.append(w)
}
app.run()
