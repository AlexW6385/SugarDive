import AppKit
import Core

final class DragButton: NSButton {
    weak var destination: DragButton?
    private var dragged = false
    override func mouseDown(with event: NSEvent) { dragged = false }
    override func mouseDragged(with event: NSEvent) { dragged = true }
    override func mouseUp(with event: NSEvent) {
        guard dragged, let destination, let window, let other = destination.window else { return }
        let p = window.convertPoint(toScreen: event.locationInWindow)
        let local = destination.convert(other.convertPoint(fromScreen: p), from: nil)
        if destination.bounds.contains(local) { destination.state = .on }
    }
}
final class Canvas: NSView {
    var items = [Element](), icons = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for e in items {
            NSColor.systemIndigo.setFill()
            NSBezierPath(roundedRect: e.rect, xRadius: 9, yRadius: 9).fill()
            (icons ? "★" : e.label as NSString).draw(
                at: NSPoint(x: e.rect.minX + 16, y: e.rect.midY - 10),
                withAttributes: [.font: NSFont.systemFont(ofSize: 25), .foregroundColor: NSColor.white])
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
        if args.contains("--drag") {
            let screen = NSScreen.main!.visibleFrame
            var buttons = [DragButton]()
            for index in 0...1 {
                let w = NSWindow(
                    contentRect: NSRect(
                        x: screen.midX + (index == 0 ? -320 : 20), y: screen.midY - 100, width: 300,
                        height: 180), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.title = "SugarDive Lab"
                let button = DragButton(
                    checkboxWithTitle: index == 0 ? "项目" : "目标文件夹", target: nil, action: nil)
                button.frame = CGRect(x: 60, y: 65, width: 180, height: 45)
                button.setAccessibilitySelected(index == 0)
                w.contentView!.addSubview(button)
                buttons.append(button)
                windows.append(w)
            }
            buttons[0].destination = buttons[1]
            windows[1].orderFront(nil)
            windows[0].makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let scene = Scene(
            min(59, max(0, Int(args.dropFirst().first ?? "") ?? 10)),
            seed: Int(args.dropFirst(2).first ?? "") ?? 42)
        for (index, mode) in ["AX", "Canvas", "Icons"].enumerated() {
            if args.contains("--canvas") && index != 1 { continue }
            if args.contains("--ax") && index != 0 { continue }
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
            // Floating panels usually sit at the top right, so stay on the left.
            if let screen = NSScreen.main?.visibleFrame {
                w.setFrameOrigin(NSPoint(x: screen.minX + 24, y: screen.midY - w.frame.height / 2))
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
