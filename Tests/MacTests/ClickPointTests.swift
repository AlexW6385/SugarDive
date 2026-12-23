import AppKit
import Core
import Testing

// AppKit may end a process whose last window goes away, which would cut the other tests short.
@MainActor private var keep: NSWindow?

// A real click on a checkbox whose frame is wider than its content, as in the Lab window.
@MainActor @Test func stretchedCheckboxIsClickedOnItsBox() {
    NSApplication.shared.setActivationPolicy(.regular)
    NSApp.finishLaunching()
    let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 400, height: 200), styleMask: [.titled], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    keep = window
    ProcessInfo.processInfo.disableAutomaticTermination("tests")
    ProcessInfo.processInfo.disableSuddenTermination()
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
        #expect(hit === button)
        button.mouseDown(with: event(.leftMouseDown))
        return button.state == .on
    }
    let wide = NSButton(checkboxWithTitle: "收藏", target: nil, action: nil)
    wide.frame = NSRect(x: 20, y: 60, width: 120, height: 38)
    let element = Element(1, "AXCheckBox", "收藏", wide.frame, [.click])
    #expect(!toggles(wide, at: element.center.x - wide.frame.minX))
    #expect(toggles(wide, at: element.aim.x - wide.frame.minX))
    wide.sizeToFit()
    let fitted = Element(1, "AXCheckBox", "收藏", wide.frame, [.click])
    #expect(toggles(wide, at: fitted.aim.x - wide.frame.minX))
}
