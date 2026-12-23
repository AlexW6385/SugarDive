import AppKit
import ApplicationServices
import Core
import Mac

// Checks against real system apps. Calculator is operated, the others are only read. Labels of the
// read-only apps can be personal, so only counts leave this file.
@MainActor enum AppCheck {
    static func run(_ session: Session) async throws {
        guard AXIsProcessTrusted() else { throw Problem.denied }
        for (name, id) in [
            ("settings", "com.apple.systempreferences"), ("fontbook", "com.apple.FontBook"),
        ] {
            Diagnostics.stage = name
            do { try await read(name, id, session) } catch {
                print("read \(name) refused \((error as? Problem).map { String(describing: $0) } ?? "error")")
            }
        }
        try await calculate(session)
        print("app passed")
    }
    // Opens an app that was not running. Nil means it was already open and is left alone.
    private static func open(_ id: String) async throws -> NSRunningApplication? {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            throw Problem.unavailable
        }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        for _ in 0..<80
        where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        return app
    }
    private static func read(_ name: String, _ id: String, _ session: Session) async throws {
        guard let app = try await open(id) else {
            print("read \(name) skipped, already open")
            return
        }
        defer { app.terminate() }
        print("read \(name) \(window(app.processIdentifier))")
        for limit in [300, 900] {
            let start = now()
            let s = try await session.desktop.observe(limit: limit, onlyPID: app.processIdentifier)
            let ms = Int((now() - start) * 1000)
            let press = s.elements.filter { $0.verbs.contains(.press) }
            let named = press.filter { !$0.label.isEmpty }
            let once = named.filter { e in s.elements.filter { $0.label == e.label }.count == 1 }
            // Saying a unique label should lead to that very control.
            let found = once.filter { Local.decide("点" + $0.label, s).target == $0.id }
            print(
                "read \(name) limit=\(limit) ms=\(ms) partial=\(s.partial) elements=\(s.elements.count) press=\(press.count) named=\(named.count) unique=\(once.count) resolved=\(found.count) scroll=\(s.elements.filter { $0.verbs.contains(.scroll) }.count)"
            )
        }
    }
    // Why a window can be refused: none has focus, or it reaches past the main display.
    private static func window(_ pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        func has(_ key: String) -> Bool {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(app, key as CFString, &value) == .success && value != nil
        }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let frames = list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }.compactMap {
            ($0[kCGWindowBounds as String] as? NSDictionary).flatMap {
                CGRect(dictionaryRepresentation: $0 as CFDictionary)
            }
        }
        return
            "focusedWindow=\(has("AXFocusedWindow")) mainWindow=\(has("AXMainWindow")) frames=\(frames.map(\.integral)) display=\(CGDisplayBounds(CGMainDisplayID()))"
    }
    private static func display(_ pid: pid_t) -> String {
        var queue = [AXUIElementCreateApplication(pid)]
        var found = [String]()
        var i = 0
        func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, key as CFString, &value) == .success ? value : nil
        }
        while i < queue.count && i < 400 {
            let e = queue[i]
            i += 1
            let role = attr(e, "AXRole") as? String
            if role == "AXMenuBar" { continue }
            if role == "AXStaticText", let text = attr(e, "AXValue") as? String { found.append(text) }
            queue += attr(e, "AXChildren") as? [AXUIElement] ?? []
        }
        return found.map { $0.filter { $0.isASCII && !$0.isWhitespace } }.joined(separator: "|")
    }
    private static func calculate(_ session: Session) async throws {
        Diagnostics.stage = "calculator open"
        guard let app = try await open("com.apple.calculator") else {
            print("calculator skipped, already open")
            return
        }
        defer { app.terminate() }
        let pid = app.processIdentifier
        let first = try await session.desktop.observe(limit: 900, onlyPID: pid)
        print("calculator labels=\(first.elements.filter { $0.verbs.contains(.press) }.map(\.label))")
        let before = display(pid)
        // An English interface, addressed in Chinese as the person would say it.
        for (digit, labels) in [
            ("7", ["7"]), ("3", ["3"]), ("5", ["5"]), ("加号", ["Add", "加"]), ("4", ["4"]),
            ("等于", ["Equals", "等于"]),
        ] {
            Diagnostics.stage = "calculator observe \(digit)"
            let start = now()
            let s = try await session.desktop.observe(limit: 900, onlyPID: pid)
            let a = Local.decide("点" + digit, s)
            guard let e = s.get(a.target), labels.contains(e.label), a.op == .press || a.op == .click else {
                print("calculator \(digit) proposal=\(a.op.rawValue)")
                throw Problem.invalid
            }
            let ms = Int((now() - start) * 1000)
            session.invalidate(.planning)
            let t = try session.gate.offer(a, s, session.gate.epoch)
            Diagnostics.stage = "calculator review \(digit)"
            let fresh = try await session.desktop.review(t)
            try session.gate.claim(t, fresh, confirmed: true)
            Diagnostics.stage = "calculator execute \(digit)"
            try await session.desktop.execute(t, session.interlock)
            session.gate.sent()
            try await Task.sleep(nanoseconds: 250_000_000)
            let verified = try await session.desktop.verify(t)
            session.gate.finish(a.op, verified: verified)
            print(
                "calculator \(digit) op=\(a.op.rawValue) locateMS=\(ms) verified=\(verified) responded=\(await session.desktop.responded(t))"
            )
        }
        let after = display(pid)
        print("calculator display before=\(before) after=\(after)")
        Diagnostics.stage = "calculator display"
        guard after != before, after.contains("739") else { throw Problem.unavailable }
    }
}
