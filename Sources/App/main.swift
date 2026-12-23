import AppKit
import Core
import Mac
import SwiftUI

final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
/// The panel belongs to an app that is never active, so its first click has to count.
final class Host: NSHostingView<Control> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let session = Session()
    /// Without a title bar, even an invisible one, which would take the clicks of the first row.
    let panel = Panel(contentRect: .zero, styleMask: [.nonactivatingPanel], backing: .buffered, defer: false)
    private var item: NSStatusItem!, monitors = [Any](), global: Any?, timer: Timer?, asked = 0.0

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
            systemSymbolName: "waveform.circle", accessibilityDescription: "SugarDive")
        let menu = NSMenu()
        menu.addItem(withTitle: "打开 SugarDive", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        NSApp.mainMenu = editing()
        panel.title = "SugarDive"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // It stays where it is while the other windows make room, as when the desktop is shown.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = Host(rootView: Control(s: session))
        host.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 364, y: frame.maxY - 24))
        }
        session.hands.release = { [weak self] in self?.giveUpKeyboard() }
        watch()
        let suite = CommandLine.arguments.dropFirst().first { $0.hasPrefix("--") }
        if suite == "--log" { session.record(to: CommandLine.arguments.last ?? "") }
        if let suite, suite != "--log" {
            Task { await Check.run(String(suite.dropFirst(2)), session, CommandLine.arguments.last ?? "") }
        } else {
            panel.orderFrontRegardless()
        }
        if let app = NSWorkspace.shared.frontmostApplication { session.arrived(app) }
        Task { await session.hands.prepare() }
    }
    /// Never seen, but without it ⌘V and its relatives do nothing in the text field.
    private func editing() -> NSMenu {
        let edit = NSMenu(title: "编辑")
        for (title, action, key) in [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
            ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ] { edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key) }
        let bar = NSMenu()
        for submenu in [NSMenu(), edit] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            bar.addItem(holder)
        }
        return bar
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
    /// Keys go to whichever window has the keyboard. The front app gets it back when the panel leaves.
    private func giveUpKeyboard() {
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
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
        monitors.append(
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
                if e.type == .flagsChanged {
                    self?.modifiers(e)
                } else if e.keyCode == 53 {
                    self?.session.flow.cancel()
                    return nil
                } else if Delegate.calls(e) {
                    self?.show()
                    return nil
                }
                return e
            } as Any)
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
        session.flow.cancel("已暂停")
        session.sleep()
    }
    /// The right Option key, alone.
    private func modifiers(_ e: NSEvent) {
        guard e.keyCode == 61 else { return }
        session.hold(
            e.modifierFlags.contains(.option)
                && e.modifierFlags.isDisjoint(with: [.command, .control, .shift]))
        tick()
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
            .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .scrollWheel, .leftMouseDragged,
        ]) { [weak self] e in
            guard let self, e.cgEvent?.getIntegerValueField(.eventSourceUserData) != synthetic else { return }
            if e.type == .flagsChanged {
                modifiers(e)
            } else if Delegate.calls(e) {
                show()
            } else {
                session.flow.touched()
            }
        }
    }
    /// ⌥⇧S brings the panel up, ready to type.
    private static func calls(_ e: NSEvent) -> Bool {
        e.type == .keyDown && e.keyCode == 1
            && e.modifierFlags.intersection([.option, .shift, .command, .control]) == [.option, .shift]
    }
    @objc func show() {
        session.settings = false
        panel.makeKeyAndOrderFront(nil)
        session.wantsText += 1
    }
}

MainActor.assumeIsolated {
    if CommandLine.arguments.last == "--check-page" {
        print(Check.page)
        exit(0)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Delegate()
    app.delegate = delegate
    app.run()
}
