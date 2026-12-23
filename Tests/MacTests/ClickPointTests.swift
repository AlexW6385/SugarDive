import AppKit
import Testing

// A real click on a checkbox whose frame is wider than its content, as in the Lab window.
@MainActor @Test func checkboxClickArea() {
    NSApplication.shared.setActivationPolicy(.regular)
    NSApp.finishLaunching()
    let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 400, height: 200), styleMask: [.titled], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
    func toggles(_ button: NSButton, at x: Double) -> Bool {
        window.contentView!.addSubview(button)
        defer { button.removeFromSuperview() }
        button.state = .off
        let point = button.convert(NSPoint(x: x, y: button.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        let hit = window.contentView!.superview!.hitTest(point)
        if hit !== button { print("clickarea hit", String(describing: hit)) }
        button.mouseDown(with: event(.leftMouseDown))
        return button.state == .on
    }
    let wide = NSButton(checkboxWithTitle: "收藏", target: nil, action: nil)
    wide.frame = NSRect(x: 20, y: 60, width: 120, height: 38)
    let hits = [8.0, 30, 45, 60, 100].map { "\($0)=\(toggles(wide, at: $0))" }
    let push = NSButton(title: "收藏", target: nil, action: nil)
    push.setButtonType(.pushOnPushOff)
    push.frame = NSRect(x: 20, y: 60, width: 120, height: 38)
    print("clickarea fitting \(wide.fittingSize) \(hits) push60=\(toggles(push, at: 60))")
}
