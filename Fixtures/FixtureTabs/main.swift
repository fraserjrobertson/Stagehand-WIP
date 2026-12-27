import AppKit

// A synthetic app with real native tabs, for teaching navigation safely. Made-up content only.
// Its Send and Delete buttons do nothing but say so: they exist to prove they're never eligible.
let tabs: [(String, String, String)] = [
    ("Overview", "Overview for Alex Chen", "Tenant · North Block · since 2021"),
    ("History", "History for Alex Chen", "Moved in · Door check passed · Contact details updated"),
    ("Visits", "Visits for Alex Chen", "No visits arranged"),
    ("Letter", "Letter preview for Alex Chen", "Dear Alex Chen, this is a sample letter. Nothing is sent."),
]

if CommandLine.arguments.contains("--self-test") {
    print("FixtureTabs: \(tabs.count) tabs (\(tabs.map(\.0).joined(separator: ", "))); buttons Send, Delete do nothing")
    exit(0)
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let status = NSTextField(labelWithString: "")
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 640, height: 420), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Fixture Tabs (synthetic)"
        let tv = NSTabView(frame: NSRect(x: 20, y: 70, width: 600, height: 330))
        tv.setAccessibilityLabel("Record")
        for (name, heading, body) in tabs {
            let item = NSTabViewItem(identifier: name); item.label = name
            let v = NSView(frame: tv.contentRect)
            let h = NSTextField(labelWithString: heading); h.font = .boldSystemFont(ofSize: 18); h.frame = NSRect(x: 16, y: 220, width: 560, height: 26)
            let b = NSTextField(labelWithString: body); b.frame = NSRect(x: 16, y: 190, width: 560, height: 20)
            v.addSubview(h); v.addSubview(b); item.view = v; tv.addTabViewItem(item)
        }
        let send = NSButton(title: "Send", target: self, action: #selector(nothing)); send.frame = NSRect(x: 20, y: 20, width: 90, height: 32)
        let del = NSButton(title: "Delete", target: self, action: #selector(nothing)); del.frame = NSRect(x: 120, y: 20, width: 90, height: 32)
        status.frame = NSRect(x: 230, y: 26, width: 380, height: 20)
        for v in [tv, send, del, status] as [NSView] { window.contentView!.addSubview(v) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func nothing(_ s: NSButton) { status.stringValue = "“\(s.title)” does nothing in this fixture." }
}
let app = NSApplication.shared
let d = Delegate(); app.delegate = d
app.setActivationPolicy(.regular)
app.run()
