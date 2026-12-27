import AppKit

// A native AppKit fixture with synthetic records only, for observing from outside. Its buttons do nothing
// but say what they would have done. Options:
//   --records path.json   records to show ([String]); default: a few synthetic names
//   --select N            which row starts selected (default 0)
//   --second-window       open a second, identical-looking window with another row selected
//   --self-test           print what it would show and exit, without any window

let args = CommandLine.arguments
func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }

let records: [String] = value("--records").flatMap { try? JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }
    ?? ["Alex Chen", "Alex Moore", "Priya Shah", "Sam Okafor"]
let select = Int(value("--select") ?? "0") ?? 0

if args.contains("--self-test") {
    print("FixtureCRM: \(records.count) synthetic records, row \(select) selected, buttons: History, Archive, Send")
    exit(0)
}

final class Records: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let names: [String]
    let status: NSTextField
    init(_ names: [String], status: NSTextField) { self.names = names; self.status = status }
    func numberOfRows(in tableView: NSTableView) -> Int { names.count }
    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let f = NSTextField(labelWithString: names[row])
        f.setAccessibilityLabel(names[row])
        return f
    }
    @objc func pressed(_ b: NSButton) {
        let t = (b.window?.contentView?.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first)
        let r = t.map { $0.selectedRow } ?? -1
        status.stringValue = "\(b.title) pressed for \(r >= 0 ? names[r] : "nothing") (fixture: no effect)"
    }
}

var keep: [AnyObject] = []

func makeWindow(title: String, selected: Int, offset: CGFloat) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(x: 200 + offset, y: 200 - offset, width: 520, height: 360),
                     styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    w.title = title
    let status = NSTextField(labelWithString: "Synthetic records only.")
    let data = Records(records, status: status)
    keep.append(data)
    let table = NSTableView()
    let col = NSTableColumn(identifier: .init("name")); col.title = "Name"; col.width = 300
    table.addTableColumn(col)
    table.dataSource = data; table.delegate = data
    let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true
    let buttons = ["History", "Archive", "Send"].map { t -> NSButton in
        let b = NSButton(title: t, target: data, action: #selector(Records.pressed(_:))); return b
    }
    let bar = NSStackView(views: buttons); bar.orientation = .horizontal
    let stack = NSStackView(views: [bar, scroll, status]); stack.orientation = .vertical; stack.alignment = .leading
    stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.widthAnchor.constraint(equalToConstant: 480).isActive = true
    scroll.heightAnchor.constraint(equalToConstant: 240).isActive = true
    w.contentView = stack
    table.reloadData()
    if selected < records.count { table.selectRowIndexes([selected], byExtendingSelection: false) }
    return w
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let main = makeWindow(title: "Fixture Records", selected: select, offset: 0)
main.makeKeyAndOrderFront(nil)
keep.append(main)
if args.contains("--second-window") {
    // Same title and layout, another record selected: the wrong-front-window case
    let other = makeWindow(title: "Fixture Records", selected: (select + 1) % max(1, records.count), offset: 40)
    other.orderFront(nil)
    keep.append(other)
}
app.activate(ignoringOtherApps: true)
app.run()
