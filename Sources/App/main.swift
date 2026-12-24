import AppKit
import Core
import Mac
import SwiftUI

/// Only the explicit text editor borrows the keyboard. The front application stays active.
final class Panel: NSPanel {
    var editing = false
    override var canBecomeKey: Bool { editing }
}
/// The panel belongs to an app that is never active, so its first click has to count.
final class Host: NSHostingView<Control> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let session = Session()
    /// Without a title bar, even an invisible one, which would take the clicks of the first row.
    let panel = Panel(contentRect: .zero, styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
    private var global: Any?, timer: Timer?, asked = 0.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.title = "SugarDive"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // It stays where it is while the other windows make room, as when the desktop is shown.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = Host(rootView: Control(s: session, edit: { [weak self] active in
            guard let panel = self?.panel else { return }
            panel.editing = active
            if active { panel.makeKey() }
            else {
                panel.makeFirstResponder(nil)
                panel.resignKey()
            }
        }))
        host.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 324, y: frame.maxY - 24))
        }
        watch()
        let arguments = Array(CommandLine.arguments.drop { !$0.hasPrefix("--") })
        if arguments.first == "--log" { session.record(to: arguments.last ?? "") }
        if !arguments.isEmpty, arguments[0] != "--log" {
            Task { await Check.run(arguments, session) }
        } else {
            panel.orderFrontRegardless()
        }
        if let app = NSWorkspace.shared.frontmostApplication { session.arrived(app) }
        Task { await session.hands.prepare() }
    }
    func applicationWillTerminate(_ notification: Notification) {
        session.engine.stop()
        let done = DispatchSemaphore(value: 0)
        let desktop = session.hands.desktop
        Task.detached {
            await desktop.release()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }
    private func watch() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
            [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            MainActor.assumeIsolated { self?.session.arrived(app) }
        }
        // Nobody is there to watch what happens.
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification,
        ] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rest() }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.rest() } }
        tick()
    }
    /// Fast while listening or while something is pending, almost idle otherwise.
    private func tick() {
        timer?.invalidate()
        session.tick()
        if now() - asked > 1 {
            asked = now()
            listenForHands()
        }
        timer = Timer.scheduledTimer(withTimeInterval: session.busy ? 0.04 : 0.5, repeats: false) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }
    private func rest() {
        session.sleep()
        session.flow.cancel("")
    }
    /// Needs the input monitoring permission, which can be given or taken at any time.
    private func listenForHands() {
        let allowed = CGPreflightListenEventAccess()
        if !allowed, let g = global {
            NSEvent.removeMonitor(g)
            global = nil
        }
        guard allowed, global == nil else { return }
        global = NSEvent.addGlobalMonitorForEvents(matching: [
            .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged,
        ]) { [weak self] e in
            guard e.cgEvent?.getIntegerValueField(.eventSourceUserData) != synthetic else { return }
            self?.session.flow.touched()
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Delegate()
    app.delegate = delegate
    app.run()
}
