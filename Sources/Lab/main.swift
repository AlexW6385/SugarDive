import AppKit
import Core

final class Canvas: NSView {
    var items = [Element](), icons = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for e in items {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: e.rect, xRadius: 9, yRadius: 9).fill()
            (icons ? "★" : e.label as NSString).draw(
                at: NSPoint(x: e.rect.minX + 16, y: e.rect.midY - 10),
                withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.white])
        }
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let e = items.first(where: { $0.rect.contains(p) }) { window?.title = "Lab · \(e.id)" }
    }
}
final class Demo: NSObject, NSApplicationDelegate {
    var windows = [NSWindow]()
    @objc func selectItem(_ sender: NSButton) { sender.window?.title = "Lab · \(sender.tag)" }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let scene = Scene(
            min(59, max(0, Int(args.dropFirst().first ?? "") ?? 10)),
            seed: Int(args.dropFirst(2).first ?? "") ?? 42)
        for (index, mode) in ["AX", "Canvas", "Icons"].enumerated() {
            let w = NSWindow(
                contentRect: NSRect(x: 80 + index * 24, y: 150 + index * 44, width: 1120, height: 660),
                styleMask: [.closable, .titled, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "SugarDive Lab · " + mode
            let canvas = Canvas(frame: w.contentView!.bounds)
            w.contentView = canvas
            if index == 0 {
                for e in scene.snapshot.elements {
                    let view: NSView
                    if e.role == "text" {
                        let field = NSTextField()
                        field.placeholderString = e.label
                        view = field
                    } else if e.role == "scroll" {
                        let scroll = NSScrollView()
                        scroll.hasVerticalScroller = true
                        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 330, height: 3000))
                        text.string = (0..<100).map { "Item \($0)" }.joined(separator: "\n\n")
                        scroll.documentView = text
                        view = scroll
                    } else {
                        let button = NSButton(
                            checkboxWithTitle: e.label, target: self, action: #selector(selectItem))
                        button.tag = e.id
                        button.isEnabled = e.enabled
                        view = button
                    }
                    view.frame = e.rect
                    canvas.addSubview(view)
                }
            } else {
                canvas.items = scene.snapshot.elements
                canvas.icons = index == 2
            }
            windows.append(w)
        }
        for w in windows.reversed() { w.makeKeyAndOrderFront(nil) }
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
let delegate = Demo()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
