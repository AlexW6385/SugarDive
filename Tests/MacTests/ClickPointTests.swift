// Mouse tracking stops the main run loop, which ends a Swift Testing process early with status 0.
// XCTest runs in its own process. The Command Line Tools have no XCTest, so this runs on CI only.
#if canImport(XCTest)
    import AppKit
    import Core
    import XCTest

    @MainActor final class ClickPointTests: XCTestCase {
        func testStretchedCheckboxIsClickedOnItsBox() {
            NSApplication.shared.setActivationPolicy(.regular)
            NSApp.finishLaunching()
            let window = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 400, height: 200), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
            let button = NSButton(checkboxWithTitle: "收藏", target: nil, action: nil)
            window.contentView!.addSubview(button)
            func toggles(at point: CGPoint) -> Bool {
                button.state = .off
                func event(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                NSApp.postEvent(event(.leftMouseUp), atStart: false)
                button.mouseDown(with: event(.leftMouseDown))
                return button.state == .on
            }
            button.frame = NSRect(x: 20, y: 60, width: 120, height: 38)
            let wide = Element(1, "AXCheckBox", "收藏", button.frame, [.click])
            XCTAssertFalse(toggles(at: wide.center))
            XCTAssertTrue(toggles(at: wide.aim))
            button.sizeToFit()
            XCTAssertTrue(toggles(at: Element(1, "AXCheckBox", "收藏", button.frame, [.click]).aim))
        }
    }
#endif
