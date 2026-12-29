import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Core

/// Marks our own events, so that they are not mistaken for the person taking over.
public let synthetic: Int64 = 0x53_7567_6172

/// Reads and operates the front window. All accessibility messages leave from here, off the main thread.
public actor Desktop {
    private var refs = [Int: AXUIElement](), window: AXUIElement?, serial = 0, windowID = 0
    private var observer: AXObserver?, observed: pid_t = 0
    /// Counts the changes the app has reported. Says how fresh a copy is and whether an action had effect.
    private var version = 0
    private var cache: (Snapshot, version: Int)?
    private var menus = [pid_t: (elements: [Element], refs: [Int: AXUIElement], at: Double)]()
    /// Apps that were asked to describe their contents, and when.
    private var opened = [pid_t: Double]()
    /// Where the last click went. A menu that it opened is found there.
    private var clicked: CGRect?
    private var lastClick = (point: CGPoint.zero, at: 0.0)
    /// Where the last read or action ended, without any text from the screen. For the check log.
    public private(set) var trace = ""

    public init() {
        // Applies to every element. An app that hangs must not hang us for longer.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.6)
    }

    // MARK: Watching

    public func forget() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observed = 0
        refs = [:]
        window = nil
        cache = nil
        version += 1
    }
    /// Browsers were asked to describe their pages. Take that back when quitting.
    public func release() {
        for pid in opened.keys {
            for key in Desktop.modes { set(AXUIElementCreateApplication(pid), key, false) }
        }
        opened = [:]
    }
    private func touch() { version += 1 }
    private func watch(_ app: AXUIElement, _ pid: pid_t) {
        guard observed != pid else { return }
        forget()
        var made: AXObserver?
        let callback: AXObserverCallback = { _, _, _, context in
            guard let context else { return }
            let desktop = Unmanaged<Desktop>.fromOpaque(context).takeUnretainedValue()
            Task { await desktop.touch() }
        }
        guard AXObserverCreate(pid, callback, &made) == .success, let made else { return }
        for key in [
            "AXFocusedUIElementChanged", "AXFocusedWindowChanged", "AXMainWindowChanged",
            "AXWindowCreated", "AXUIElementDestroyed", "AXLayoutChanged", "AXValueChanged",
            "AXTitleChanged", "AXSelectedChildrenChanged", "AXSelectedRowsChanged",
            "AXSelectedTextChanged", "AXWindowMoved", "AXWindowResized", "AXMenuOpened", "AXMenuClosed",
            "AXCreated", "AXRowCountChanged", "AXLoadComplete", "AXSheetCreated",
        ] { AXObserverAddNotification(made, app, key as CFString, Unmanaged.passUnretained(self).toOpaque()) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        observer = made
        observed = pid
    }

    // MARK: Reading the window

    /// Right after an app comes to the front it can take a moment to name its window.
    private func focused(_ app: AXUIElement, _ pid: pid_t, wait: Double) async throws -> AXUIElement? {
        let deadline = now() + wait
        while true {
            var raw: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(app, "AXFocusedWindow" as CFString, &raw)
            if status == .success, let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
                return (raw as! AXUIElement)
            }
            if status == .apiDisabled || status == .notImplemented { throw Problem.denied }
            if now() >= deadline { return element(app, "AXMainWindow") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
    /// `fresh` rules out a recent copy and gives slow windows the time they need. Otherwise this answers
    /// quickly with what there is, since many requests are not about the window at all.
    public func look(_ pid: pid_t, fresh: Bool = true, wide: Bool = false) async throws -> Snapshot {
        guard AXIsProcessTrusted(), pid != getpid(), !IsSecureEventInputEnabled() else {
            throw Problem.denied
        }
        let app = AXUIElementCreateApplication(pid)
        watch(app, pid)
        let front = try await focused(app, pid, wait: fresh ? 0.6 : 0.1)
        // A question such as "wants to show notifications" lies on the page like a note. The page below it can
        // still be used.
        let page = front.flatMap { below($0, app) }
        let note = page == nil ? nil : front
        guard let w = page ?? front, let bounds = frame(w).map(visible), !bounds.isEmpty else {
            // An app without a window still has menus and can be left.
            window = nil
            serial += 1
            return Snapshot(serial, [], pid: pid, window: 0, bounds: CGDisplayBounds(CGMainDisplayID()))
        }
        if !fresh, !wide, let cache, cache.version == version, let window, CFEqual(window, w),
            cache.0.bounds == bounds,
            now() - cache.0.time < 1.5
        {
            return cache.0
        }
        var s = read(app, w, pid, bounds, note)
        if !s.secret, hollow(s) {
            if opened[pid] == nil {
                // Browsers build this description only when somebody asks for it, which takes a few seconds.
                opened[pid] = now()
                for key in Desktop.modes { set(app, key, true) }
            }
            while fresh, !s.secret, hollow(s), let since = opened[pid], now() - since < 5 {
                try await Task.sleep(nanoseconds: 150_000_000)
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                    throw Problem.stale
                }
                s = read(app, w, pid, bounds, note)
            }
        }
        if wide, !s.secret { s.elements += others(app, w, pid) }
        cache = wide ? nil : (s, version)
        return s
    }
    /// The window that a small one lies on, unless that one has to be answered first.
    private func below(_ note: AXUIElement, _ app: AXUIElement) -> AXUIElement? {
        guard value(note, "AXModal") as? Bool != true, let r = frame(note), !r.isEmpty else { return nil }
        let all =
            [element(app, "AXMainWindow")].compactMap { $0 }
            + (value(app, "AXWindows") as? [AXUIElement] ?? [])
        return all.first { w in
            guard !CFEqual(w, note), value(w, "AXMinimized") as? Bool != true, let b = frame(w) else {
                return false
            }
            return b.insetBy(dx: -20, dy: -20).contains(r) && b.width * b.height > 4 * r.width * r.height
        }
    }
    /// Brings a running app to the front with its window, without the help of the system.
    func raise(_ pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        if let w = element(app, "AXMainWindow") ?? (value(app, "AXWindows") as? [AXUIElement])?.first {
            AXUIElementPerformAction(w, "AXRaise" as CFString)
        }
        set(app, "AXFrontmost", true)
    }
    private static let modes = ["AXManualAccessibility", "AXEnhancedUserInterface"]
    private func set(_ app: AXUIElement, _ key: String, _ on: Bool) {
        AXUIElementSetAttributeValue(app, key as CFString, on ? kCFBooleanTrue : kCFBooleanFalse)
    }
    /// The part of a window that is on a screen.
    private func visible(_ r: CGRect) -> CGRect {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        let parts = ids.prefix(Int(n)).map { CGDisplayBounds($0).intersection(r) }.filter {
            !$0.isNull && !$0.isEmpty
        }
        return parts.dropFirst().reduce(parts.first ?? .zero) { $0.union($1) }
    }
    /// Below its toolbar the window says nothing about what it shows.
    private func hollow(_ s: Snapshot) -> Bool {
        let area = s.bounds.width * s.bounds.height
        guard s.window != 0, area > 60_000 else { return false }
        let known = s.elements.filter {
            ($0.active || !$0.names.isEmpty) && $0.rect.width * $0.rect.height < area * 0.6 || $0.active
        }
        var hits = 0
        for i in 0..<8 {
            for j in 0..<8 {
                let p = CGPoint(
                    x: s.bounds.minX + s.bounds.width * (Double(i) + 0.5) / 8,
                    y: s.bounds.minY + s.bounds.height * (0.2 + 0.78 * (Double(j) + 0.5) / 8))
                if known.contains(where: { $0.rect.contains(p) }) { hits += 1 }
            }
        }
        trace += " covered=\(hits)/64"
        return hits < 5 && !s.elements.contains { $0.role == "AXWebArea" }
    }

    private static let pressable: Set<String> = [
        "AXButton", "AXCheckBox", "AXSwitch", "AXRadioButton", "AXTab", "AXPopUpButton", "AXMenuButton",
        "AXLink", "AXDisclosureTriangle", "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField",
        "AXSecureTextField", "AXSlider", "AXIncrementor", "AXMenuItem", "AXColorWell", "AXDateField",
        "AXTimeField", "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
    ]
    private static let leaves: Set<String> = [
        "AXStaticText", "AXCheckBox", "AXSwitch", "AXRadioButton", "AXTab", "AXSlider", "AXTextField",
        "AXTextArea", "AXSearchField", "AXSecureTextField", "AXScrollBar", "AXValueIndicator",
        "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton", "AXBusyIndicator",
        "AXProgressIndicator", "AXSplitter", "AXColumn", "AXRulerMarker", "AXRuler",
    ]
    /// Unnamed ones that still matter, as places to scroll or as a hint where something is.
    private static let places: Set<String> = [
        "AXScrollArea", "AXWebArea", "AXToolbar", "AXRow", "AXCell", "AXSheet", "AXTable", "AXOutline",
        "AXList", "AXGroup", "AXDialog", "AXPopover",
    ]
    private func read(
        _ app: AXUIElement, _ w: AXUIElement, _ pid: pid_t, _ bounds: CGRect, _ note: AXUIElement? = nil
    ) -> Snapshot {
        if window == nil || !CFEqual(window!, w) { windowID += 1 }
        window = w
        serial += 1
        refs = [:]
        let start = now()
        let deadline = start + 0.7
        let focus = element(app, "AXFocusedUIElement")
        // Some AX controls report the secure subrole before secure event input has been enabled.
        if let focus, value(focus, "AXSubrole") as? String == "AXSecureTextField" {
            var protected = Snapshot(serial, [], pid: pid, window: windowID)
            protected.secret = true
            return protected
        }
        // Dialogs say which button answers yes and which one leaves.
        let answers = [("AXDefaultButton", ["确定", "确认", "好"]), ("AXCancelButton", ["取消"])].compactMap {
            key, names in
            element(w, key).map { ($0, names) }
        }
        var items = [Element]()
        var places = [Int: Int]()
        var focused: Int?
        var loading = false
        var page = false
        // Children can be outside a scroll view even when their centers lie in the window.
        var clip = [0: bounds]
        var queue = [(w, 0)]
        if let note { queue.insert((note, 0), at: 0) }
        // An open menu lies on top of everything, so its items come first.
        if let menu = openMenu(focus) { queue.insert((menu, 0), at: 0) }
        var i = 0
        while i < queue.count, i < 4000, now() < deadline {
            let (e, parent) = queue[i]
            i += 1
            guard var f = Facts(e) else { continue }
            if f.role == "AXWebArea" {
                page = true
                if value(e, "AXLoaded") as? Bool == false { loading = true }
            }
            let isWindow = CFEqual(e, w)
            // Nothing inside a container that is scrolled away can be seen. The rest of a list such as the
            // sections of the settings is still worth knowing, the rest of a web page is too much.
            let away =
                f.rect.map { !$0.isEmpty && !$0.intersects(clip[parent] ?? bounds) } == true && !isWindow
                && !f.role.hasPrefix("AXMenu")
            if away, page || items.count > 300 { continue }
            // Lists keep the names of their files in fields, because they can be renamed there.
            if f.role == "AXTextField", let p = places[parent], ["AXCell", "AXRow"].contains(items[p].role),
                focus.map({ !CFEqual($0, e) }) ?? true, let name = value(e, "AXValue") as? String
            {
                f.role = "AXCell"
                f.add(name)
            }
            var container = parent
            var active = Desktop.pressable.contains(f.role)
            let small = f.rect.map { $0.width < 260 && $0.height < 120 } ?? false
            if !active, small,
                ["AXGroup", "AXImage", "AXCell", "AXUnknown", "AXGenericElement", "AXHeading"].contains(
                    f.role)
            {
                active = actions(e).contains("AXPress")
            }
            if active {
                for (button, names) in answers where CFEqual(button, e) { for n in names { f.add(n) } }
            }
            if active, f.names.isEmpty, !Facts.frame.contains(f.role),
                let help = value(e, "AXHelp") as? String
            {
                f.add(help)
            }
            if let r = f.rect, r.width > 2, r.height > 2, !isWindow,
                f.role.hasPrefix("AXMenu") || away || bounds.contains(CGPoint(x: r.midX, y: r.midY)),
                active || !f.names.isEmpty || Desktop.places.contains(f.role)
            {
                let id = i
                refs[id] = e
                container = id
                if let focus, CFEqual(e, focus) { focused = id }
                places[id] = items.count
                let outer = clip[parent] ?? bounds
                clip[id] = f.role == "AXScrollArea" ? outer.intersection(r) : outer
                items.append(
                    Element(
                        id, f.role, f.names, r, active: active, enabled: f.enabled, state: f.state,
                        parent: parent))
                items[items.count - 1].hidden = away
                // A link or a button often keeps its text in a child.
                if let name = f.names.first, let p = places[parent], items[p].active || away,
                    items[p].names.isEmpty
                {
                    items[p].names = [name]
                }
            } else if let focus, CFEqual(e, focus), let r = f.rect {
                // Typing goes here even when it has no name and an unusual role.
                focused = i
                refs[i] = e
                items.append(
                    Element(i, f.role, f.names, r, active: active, enabled: f.enabled, parent: parent))
            }
            if Desktop.leaves.contains(f.role) || (f.role == "AXPopUpButton") { continue }
            queue += children(e, f.role).map { ($0, container) }
        }
        // Asking whether to keep a document, macOS calls the way out Delete, which nobody would say.
        func button(_ names: [String]) -> Int? {
            items.firstIndex { e in e.role == "AXButton" && names.contains(where: e.label.hasPrefix) }
        }
        if button(["Save", "存储", "保存"]) != nil, button(["Cancel", "取消"]) != nil,
            let n = button(["Delete", "Don’t Save", "Don't Save", "删除", "不存储"])
        {
            items[n].names += ["不保存", "不用保存", "不存储", "不要保存"]
        }
        trace =
            "read nodes=\(i) elements=\(items.count) partial=\(i < queue.count) ms=\(Int((now() - start) * 1000))"
        var s = Snapshot(
            serial, items.filter { !$0.hidden }, pid: pid, window: windowID, focus: focused,
            partial: i < queue.count,
            bounds: bounds, time: start)
        s.hidden = items.filter { $0.hidden && !$0.names.isEmpty && ($0.active || $0.kind == .row) }
        // Some windows only have a name on their tab.
        let title = value(w, "AXTitle") as? String ?? ""
        s.title = String(
            (title.isEmpty
                ? s.elements.first { $0.kind == .tab && ["1", "selected"].contains($0.state) }?.label ?? ""
                : title).prefix(
                    60))
        s.full = value(w, "AXFullScreen") as? Bool == true
        s.loading = loading
        return s
    }
    private func children(_ e: AXUIElement, _ role: String) -> [AXUIElement] {
        // Long lists only say which rows can be seen when asked for them. Short ones are read as a whole.
        if ["AXTable", "AXOutline", "AXList", "AXBrowser"].contains(role) {
            if let all = (value(e, "AXRows") ?? value(e, "AXChildren")) as? [AXUIElement], all.count <= 120 {
                return all + (element(e, "AXHeader").map { [$0] } ?? [])
            }
            for key in ["AXVisibleRows", "AXVisibleChildren"] {
                if let list = value(e, key) as? [AXUIElement], !list.isEmpty {
                    return list + (element(e, "AXHeader").map { [$0] } ?? [])
                }
            }
        }
        return value(e, "AXChildren") as? [AXUIElement] ?? []
    }
    /// Apps attach menus to very different elements. All of them show up at the pointer, at the last click,
    /// on the button that was pressed or right below it.
    private func openMenu(_ focus: AXUIElement?) -> AXUIElement? {
        func top(_ start: AXUIElement?) -> AXUIElement? {
            var e = start
            var menu: AXUIElement?
            for _ in 0..<8 {
                guard let item = e, let role = value(item, "AXRole") as? String, role.hasPrefix("AXMenu"),
                    role != "AXMenuBar",
                    role != "AXMenuBarItem", role != "AXMenuButton"
                else { break }
                if role == "AXMenu" { menu = item }
                e = element(item, "AXParent")
            }
            return menu
        }
        if let menu = top(focus) { return menu }
        var spots = [CGPoint]()
        if let p = CGEvent(source: nil)?.location { spots += [p, CGPoint(x: p.x + 14, y: p.y + 12)] }
        if let c = clicked {
            spots += [
                CGPoint(x: c.midX, y: c.midY), CGPoint(x: c.minX + 14, y: c.maxY + 14),
                CGPoint(x: c.midX + 14, y: c.midY + 12),
            ]
        }
        for p in spots { if let menu = top(hit(p)) { return menu } }
        clicked = nil
        return nil
    }
    /// Named things in the other windows of the app, as places to drop something.
    private func others(_ app: AXUIElement, _ front: AXUIElement, _ pid: pid_t) -> [Element] {
        var out = [Element]()
        var id = 5000
        let deadline = now() + 0.3
        for w in value(app, "AXWindows") as? [AXUIElement] ?? []
        where !CFEqual(w, front) && value(w, "AXMinimized") as? Bool != true {
            guard let area = frame(w).map(visible), !area.isEmpty else { continue }
            var queue = [w]
            var i = 0
            while i < queue.count, i < 400, now() < deadline {
                let e = queue[i]
                i += 1
                guard let f = Facts(e) else { continue }
                if i > 1, let r = f.rect, !f.names.isEmpty, r.width > 2, r.height > 2,
                    area.contains(CGPoint(x: r.midX, y: r.midY)),
                    let top = hit(CGPoint(x: r.midX, y: r.midY)), related(top, e)
                {
                    refs[id] = e
                    out.append(Element(id, f.role, f.names, r, active: false, state: f.state, path: ["drop"]))
                    id += 1
                }
                if !Desktop.leaves.contains(f.role) { queue += children(e, f.role) }
            }
        }
        return out
    }
    public func underPointer(_ pid: pid_t) -> Element? {
        guard let p = CGEvent(source: nil)?.location, let e = hit(p), process(e) == pid else { return nil }
        return Element(8999, "pointer", ["鼠标处"], CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2))
    }

    // MARK: Menus

    /// Every command the app offers, with its shortcut. Titles hardly change, so a copy is kept.
    public func menu(_ pid: pid_t, maxAge: Double = 60) -> [Element] {
        if let old = menus[pid], now() - old.at < maxAge { return old.elements }
        guard let bar = element(AXUIElementCreateApplication(pid), "AXMenuBar") else { return [] }
        let keys =
            [
                "AXTitle", "AXMenuItemCmdChar", "AXMenuItemCmdModifiers", "AXMenuItemCmdVirtualKey",
                "AXChildren", "AXRole",
            ] as CFArray
        var out = [Element]()
        var refs = [Int: AXUIElement]()
        var queue: [(AXUIElement, [String])] = [(bar, [])]
        var i = 0
        let deadline = now() + 1.5
        while i < queue.count, i < 3000, now() < deadline {
            let (e, path) = queue[i]
            i += 1
            var raw: CFArray?
            guard
                AXUIElementCopyMultipleAttributeValues(e, keys, AXCopyMultipleAttributeOptions(), &raw)
                    == .success,
                let v = raw as? [AnyObject], v.count == 6
            else { continue }
            let title = (v[0] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let role = v[5] as? String ?? ""
            let kids = v[4] as? [AXUIElement] ?? []
            var next = path
            if ["AXMenuItem", "AXMenuBarItem"].contains(role), !title.isEmpty {
                next.append(title)
                let id = 10_000 + i
                refs[id] = e
                let chord = Desktop.chord(v[1] as? String, v[2] as? Int, v[3] as? Int)
                out.append(Element(id, role, [title], enabled: true, place: .menu, chord: chord, path: next))
            }
            // Services and recent files are long and not commands of the app.
            if next.count < 4 { queue += kids.map { ($0, next) } }
        }
        menus[pid] = (out, refs, now())
        return out
    }
    static func chord(_ char: String?, _ mods: Int?, _ code: Int?) -> Chord? {
        var key = (char ?? "").lowercased()
        if let code, let name = Keys.names[CGKeyCode(code)] {
            if key.isEmpty || !key.first!.isLetter && !key.first!.isNumber { key = name }
        }
        guard !key.isEmpty, let mods else { return nil }
        var m: Chord.Mods = mods & 8 == 0 ? .command : []
        if mods & 1 != 0 { m.insert(.shift) }
        if mods & 2 != 0 { m.insert(.option) }
        if mods & 4 != 0 { m.insert(.control) }
        return Chord(key, m)
    }

    // MARK: Checking a plan against the screen

    private func hit(_ p: CGPoint, in app: AXUIElement = AXUIElementCreateSystemWide()) -> AXUIElement? {
        var e: AXUIElement?
        return AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &e) == .success ? e : nil
    }
    /// What a click there reaches. Some apps lay a clear window over the whole screen, to draw a glow or a
    /// pointer, and let every click through. If they did not, nothing could be clicked at all.
    private func hit(_ p: CGPoint, for pid: pid_t) -> AXUIElement? {
        let first = hit(p)
        guard let top = first, ![pid, getpid()].contains(process(top)) else { return first }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        let above = (list ?? []).lazy.filter { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == process(top),
                let b = w[kCGWindowBounds as String] as? [String: Any],
                let r = CGRect(dictionaryRepresentation: b as CFDictionary)
            else { return false }
            return r.contains(p)
        }
        guard let w = above.first, let layer = w[kCGWindowLayer as String] as? Int, layer > 0,
            let b = w[kCGWindowBounds as String] as? [String: Any],
            let r = CGRect(dictionaryRepresentation: b as CFDictionary)
        else { return top }
        var display = CGDirectDisplayID()
        var n: UInt32 = 0
        guard CGGetDisplaysWithPoint(p, 1, &display, &n) == .success, n > 0 else { return top }
        let screen = CGDisplayBounds(display)
        let part = r.intersection(screen)
        guard part.width * part.height > 0.9 * screen.width * screen.height else { return top }
        return hit(p, in: AXUIElementCreateApplication(pid)) ?? top
    }
    /// The point belongs to the target when one of them lies inside the other. Apps differ in how deep they
    /// answer, some only name the window. A sheet or a popover on top would name itself.
    private func related(_ top: AXUIElement, _ e: AXUIElement) -> Bool {
        contains(e, top) || contains(top, e)
    }
    /// Part of the frame of a window that says and does nothing itself.
    private func mute(_ e: AXUIElement) -> Bool {
        guard let f = Facts(e), ["AXGroup", "AXUnknown"].contains(f.role), f.names.isEmpty,
            !actions(e).contains("AXPress")
        else { return false }
        var next = element(e, "AXParent")
        for _ in 0..<40 {
            guard let p = next else { break }
            let role = value(p, "AXRole") as? String
            if ["AXWebArea", "AXSheet", "AXPopover", "AXMenu"].contains(role) { return false }
            if role == "AXWindow" { return true }
            next = element(p, "AXParent")
        }
        return false
    }
    /// Whether a click at the target of the last plan arrives there.
    private var reached = true
    // Pin the exact reviewed objects. A background observation rebuilds refs and reuses its indices.
    private var reviewed: (ticket: UUID, ref: AXUIElement?, destination: AXUIElement?)?
    private var position: (ticket: UUID, ref: AXUIElement, expected: Position)?
    public func review(_ t: Ticket) throws -> Plan {
        let plan = t.plan
        reached = true
        reviewed = nil
        if plan.target?.place == .app { return plan }
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { throw Problem.denied }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == t.snapshot.pid else {
            throw Problem.stale
        }
        if let e = plan.target, e.place == .menu {
            // An index can be reused when the application updates its menu.
            guard let ref = menus[t.snapshot.pid]?.refs[e.id], let title = value(ref, "AXTitle") as? String,
                String(title.trimmingCharacters(in: .whitespaces).prefix(90)) == e.label
            else {
                menus[t.snapshot.pid] = nil
                throw Problem.stale
            }
            reviewed = (t.nonce, ref, nil)
            return plan
        }
        for e in [plan.target, plan.to].compactMap({ $0 }) {
            if e.role == "pointer" { continue }
            if e.role == "grid" || e.role == "OCR" {
                guard let top = hit(e.center, for: t.snapshot.pid),
                    process(top) == t.snapshot.pid || process(top) == getpid()
                else { throw Problem.denied }
                continue
            }
            guard let ref = refs[e.id], let f = Facts(ref), let r = f.rect else { throw Problem.stale }
            trace = "review role=\(f.role) enabled=\(f.enabled)"
            guard f.role == e.role || (f.role == "AXTextField" && e.role == "AXCell"),
                abs(r.midX - e.rect.midX) < 4, abs(r.midY - e.rect.midY) < 4,
                !Facts.toggles.contains(e.role) || f.state == e.state,
                f.names.isEmpty || e.names.isEmpty || !Set(f.names.map { String($0.prefix(90)) }).isDisjoint(with: e.names)
            else { throw Problem.stale }
            guard f.enabled else { throw Problem.unavailable }
            if e.hidden {
                guard plan.action.op != .drag else { throw Problem.denied }
                reached = false
                continue
            }
            guard var top = hit(e.aim, for: t.snapshot.pid) else { throw Problem.denied }
            if !related(top, ref), process(top) == t.snapshot.pid {
                // Players hide their controls until the pointer comes.
                mouse(.mouseMoved, e.aim)
                usleep(300_000)
                top = hit(e.aim, for: t.snapshot.pid) ?? top
            }
            let owner = process(top)
            trace +=
                " top=\(value(top, "AXRole") as? String ?? "?") \(frame(top).map { "\($0)" } ?? "") app=\(NSRunningApplication(processIdentifier: owner)?.localizedName ?? "?") sameApp=\(owner == t.snapshot.pid) own=\(owner == getpid())"
            // Scrolling happens wherever the pointer is, so any part of the same window will do.
            if related(top, ref) || (plan.action.op == .scroll && owner == t.snapshot.pid) { continue }
            reached = false
            // Tab bars answer with an empty group next to the tab. The app itself is asked to press the tab, so
            // it does not matter that the pointer would not reach it.
            if owner == t.snapshot.pid, plan.action.op == .press, e.active, mute(top) { continue }
            // Something of the same app on top, such as a sheet, blocks the target. Another app floating
            // above, or our own panel, only matters when the mouse has to go there.
            guard owner != t.snapshot.pid, plan.action.op == .press && e.active || owner == getpid() else {
                throw Problem.denied
            }
        }
        reviewed = (t.nonce, plan.target.flatMap { refs[$0.id] }, plan.to.flatMap { refs[$0.id] })
        return plan
    }

    // MARK: Acting

    private func post(_ event: CGEvent?) {
        event?.setIntegerValueField(.eventSourceUserData, value: synthetic)
        event?.post(tap: .cghidEventTap)
    }
    private func mouse(_ kind: CGEventType, _ p: CGPoint, right: Bool = false, count: Int64 = 1) {
        let e = CGEvent(
            mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p,
            mouseButton: right ? .right : .left)
        e?.setIntegerValueField(.mouseEventClickState, value: count)
        post(e)
    }
    /// Moves the pointer the way a hand does, fast and then slower, in about a tenth of a second.
    private func glide(_ p: CGPoint, _ check: () throws -> Void) throws {
        guard let from = CGEvent(source: nil)?.location, hypot(p.x - from.x, p.y - from.y) > 4 else { return }
        for i in 1...10 {
            try check()
            let t = 1 - pow(1 - Double(i) / 10, 3)
            mouse(.mouseMoved, CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t))
            usleep(11_000)
        }
    }
    private func click(_ p: CGPoint, right: Bool = false, times: Int = 1, _ check: () throws -> Void) throws {
        // Lists of macOS 27 count clicks themselves, so one that follows too soon joins the last one. A
        // person never clicks that fast in two places, but two steps in a row do.
        let pause = lastClick.at + NSEvent.doubleClickInterval - now()
        if pause > 0, times > 1 || hypot(p.x - lastClick.point.x, p.y - lastClick.point.y) < 6 {
            usleep(UInt32(pause * 1_000_000))
        }
        defer { lastClick = (p, now()) }
        // Arrive first and hold briefly, as a hand does. Controls can miss an instant press.
        try check()
        mouse(.mouseMoved, p)
        usleep(20_000)
        for i in 1...times {
            try check()
            mouse(right ? .rightMouseDown : .leftMouseDown, p, right: right, count: Int64(i))
            usleep(25_000)
            mouse(right ? .rightMouseUp : .leftMouseUp, p, right: right, count: Int64(i))
            // Two clicks that come too close together count as one in some lists.
            usleep(times > 1 ? 70_000 : 20_000)
        }
    }
    public func strike(_ chord: Chord) throws {
        guard let code = Keys.codes[chord.key] else { throw Problem.invalid }
        var flags = CGEventFlags()
        if chord.mods.contains(.command) { flags.insert(.maskCommand) }
        if chord.mods.contains(.shift) { flags.insert(.maskShift) }
        if chord.mods.contains(.option) { flags.insert(.maskAlternate) }
        if chord.mods.contains(.control) { flags.insert(.maskControl) }
        if Keys.function.contains(chord.key) { flags.insert(.maskSecondaryFn) }
        if ["left", "right", "up", "down"].contains(chord.key) {
            flags.insert([.maskSecondaryFn, .maskNumericPad])
        }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            e?.flags = flags
            post(e)
            usleep(8_000)
        }
    }
    public func perform(_ t: Ticket, _ lock: Interlock) throws {
        let plan = t.plan
        let a = plan.action
        let pid = t.snapshot.pid
        func check() throws {
            try lock.check(t.epoch)
            guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { throw Problem.denied }
            guard
                plan.target?.place == .app
                    || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            else {
                throw Problem.stale
            }
        }
        try check()
        var e = plan.target
        guard let reviewed, reviewed.ticket == t.nonce else { throw Problem.stale }
        let ref = reviewed.ref
        if e?.hidden == true, let ref {
            AXUIElementPerformAction(ref, "AXScrollToVisible" as CFString)
            for _ in 0..<10 {
                usleep(40_000)
                try check()
                guard let r = frame(ref), t.snapshot.bounds.contains(CGPoint(x: r.midX, y: r.midY))
                else { continue }
                e!.rect = r
                if let top = hit(e!.aim, for: pid), related(top, ref) {
                    reached = true
                    break
                }
            }
            guard reached else { throw Problem.unavailable }
        }
        // Moving over a control can replace it. Check again just before mouse down.
        func atTarget() throws {
            try check()
            guard let e, let top = hit(e.aim, for: pid), process(top) == pid else { throw Problem.denied }
            if let ref {
                guard related(top, ref), let facts = Facts(ref), facts.enabled,
                    !facts.role.contains("Secure"), let r = facts.rect,
                    abs(r.midX - e.rect.midX) < 4, abs(r.midY - e.rect.midY) < 4,
                    facts.names.isEmpty || e.names.isEmpty ||
                        !Set(facts.names.map { String($0.prefix(90)) }).isDisjoint(with: e.names)
                else { throw Problem.stale }
            }
            try check()
        }
        clicked = e?.rect
        switch a.op {
        case .press:
            guard let e else { throw Problem.invalid }
            for i in 0..<a.times {
                if i > 0 { usleep(60_000) }
                try check()
                if e.place == .menu, let ref {
                    // Apps update what is available only when a menu opens, so a grey item may well work.
                    // The shortcut asks the app itself.
                    if value(ref, "AXEnabled") as? Bool != false, press(ref) { continue }
                    guard let chord = e.chord else { throw Problem.unavailable }
                    try strike(chord)
                    continue
                }
                // The pointer goes there and clicks, so the person sees what happens. What it cannot reach the
                // app is asked to press.
                if !reached {
                    guard let ref, e.active, press(ref) else { throw Problem.denied }
                    continue
                }
                guard e.place == .window else { throw Problem.unavailable }
                if i == 0 { try glide(e.aim, check) }
                try click(e.aim, atTarget)
            }
        case .doubleClick:
            try glide(e!.aim, check)
            try click(e!.aim, times: 2, atTarget)
        case .rightClick:
            try glide(e!.aim, check)
            try click(e!.aim, right: true, atTarget)
        case .hover: try glide(e!.center, check)
        case .focus: try focus(e!, ref, check)
        case .drag:
            try atTarget()
            if let destination = reviewed.destination {
                guard let top = hit(plan.to!.center, for: pid), related(top, destination)
                else { throw Problem.stale }
            }
            try Trajectory.drag(
                from: e!.center, to: plan.to!.center,
                check: {
                    usleep(12_500)
                    try check()
                }, post: { p, first in mouse(first ? .leftMouseDown : .leftMouseDragged, p) },
                release: { p in
                    usleep(40_000)
                    mouse(.leftMouseUp, p)
                })
        case .scroll: try scroll(a.scroll!, a.times, e, ref, t, check)
        case .slide: try slide(e!, ref, a.text!, t.nonce, check)
        case .key:
            if plan.tabsRemaining != nil {
                guard windowID == t.snapshot.window, let window,
                      let current = element(AXUIElementCreateApplication(pid), "AXFocusedWindow"),
                      CFEqual(current, window), element(current, "AXSheet") == nil,
                      value(current, "AXModal") as? Bool != true else { throw Problem.stale }
            }
            for _ in 0..<a.times {
                try check()
                try strike(a.chord!)
                usleep(15_000)
            }
        case .type:
            if let e { try focus(e, ref, check) }
            func editing() throws {
                try check()
                if let ref {
                    guard let field = element(AXUIElementCreateApplication(pid), "AXFocusedUIElement"),
                        contains(ref, field), value(field, "AXSubrole") as? String != "AXSecureTextField"
                    else { throw Problem.denied }
                }
            }
            try editing()
            // Web fields can hide the old query from AXValue. Select inside the
            // verified field even when the value appears blank.
            if plan.replacesQuery {
                guard ref != nil else { throw Problem.denied }
                try strike(Chord("a", .command))
                usleep(60_000)
                try editing()
            }
            if t.plan.resetNumber {
                guard e == nil, a.text?.allSatisfy({ $0.isNumber || $0 == "." }) == true else { throw Problem.denied }
                try strike(Chord("escape"))
                usleep(50_000)
                try editing()
            }
            try type(a.text!, editing, alone: e == nil)
            if a.submit {
                usleep(60_000)
                try editing()
                try strike(Chord("return"))
            }
        case .open, .quit, .hide, .web, .volume, .brightness: throw Problem.invalid
        }
    }
    /// Types into the address field, which ⌘L reaches in every browser. `apart` opens a new tab for it.
    func look(up text: String, in pid: pid_t, apart: Bool, _ stop: () throws -> Void) throws {
        func check() throws {
            try stop()
            guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { throw Problem.denied }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                throw Problem.stale
            }
        }
        try check()
        if apart {
            try strike(Chord("t", .command))
            usleep(300_000)
            try check()
        }
        try strike(Chord("l", .command))
        usleep(120_000)
        let app = AXUIElementCreateApplication(pid)
        guard let address = element(app, "AXFocusedUIElement"), let facts = Facts(address),
            ["AXTextField", "AXComboBox", "AXSearchField"].contains(facts.role), facts.enabled
        else { throw Problem.denied }
        // Never let a page's input box receive a query meant for the address bar.
        var ancestor = element(address, "AXParent")
        for _ in 0..<40 {
            guard let ref = ancestor else { break }
            let role = value(ref, "AXRole") as? String
            if role == "AXWebArea" { throw Problem.denied }
            if role == "AXWindow" || role == "AXToolbar" { break }
            ancestor = element(ref, "AXParent")
        }
        func stillEditing() throws {
            try check()
            guard let field = element(app, "AXFocusedUIElement"), CFEqual(field, address),
                value(field, "AXSubrole") as? String != "AXSecureTextField"
            else { throw Problem.denied }
        }
        try type(text, stillEditing, alone: false)
        usleep(60_000)
        try stillEditing()
        try strike(Chord("return"))
    }
    private func reading(_ ref: AXUIElement, _ key: String = "AXValue") -> Double? {
        (value(ref, key) as? NSNumber)?.doubleValue
    }

    /// Prefer a settable AX value. Clicking is safe only if the actual point still belongs to the slider.
    private func slide(
        _ e: Element, _ ref: AXUIElement?, _ to: String, _ nonce: UUID, _ check: () throws -> Void
    ) throws {
        guard let ref, let low = reading(ref, "AXMinValue"), let high = reading(ref, "AXMaxValue"),
            let expected = Position.slider(to, min: low, max: high), case .target(let goal, _) = expected,
            let start = reading(ref)
        else { throw Problem.unavailable }
        position = (nonce, ref, expected)
        if expected.accepts(start) { return }
        try check()
        switch AXUIElementSetAttributeValue(ref, "AXValue" as CFString, goal as CFNumber) {
        case .success, .cannotComplete: return
        default: break
        }
        let s = min(0.995, max(0.005, (goal - low) / (high - low)))
        let r = e.rect
        let point =
            r.width >= r.height
            ? CGPoint(x: r.minX + r.width * s, y: r.midY) : CGPoint(x: r.midX, y: r.maxY - r.height * s)
        try click(point) {
            try check()
            guard let top = hit(point, for: process(ref)), related(top, ref) else { throw Problem.denied }
        }
    }
    /// False when the element has no such action, in which case nothing happened yet.
    private func press(_ e: AXUIElement) -> Bool {
        switch AXUIElementPerformAction(e, "AXPress" as CFString) {
        // An app that opens a menu only answers once the menu is closed again.
        case .success, .cannotComplete: return true
        default: return false
        }
    }
    private func focus(_ e: Element, _ ref: AXUIElement?, _ check: () throws -> Void) throws {
        func focused() -> Bool {
            guard let ref, let now = element(AXUIElementCreateApplication(process(ref)), "AXFocusedUIElement")
            else { return false }
            return CFEqual(now, ref) || contains(ref, now)
        }
        if focused() { return }
        if let ref, AXUIElementSetAttributeValue(ref, "AXFocused" as CFString, kCFBooleanTrue) == .success {
            for _ in 0..<6 {
                if focused() { return }
                usleep(20_000)
            }
        }
        try click(e.aim, check)
        for _ in 0..<10 {
            usleep(20_000)
            if focused() { return }
        }
        throw Problem.unavailable
    }
    /// `alone` sends each character by itself, as keys come from a hand. Windows without a text field need that.
    private func type(_ text: String, _ check: () throws -> Void, alone: Bool) throws {
        // Long strings in one event get cut off, so send them in pieces that keep each character whole.
        var piece = [UInt16]()
        func flush() throws {
            guard !piece.isEmpty else { return }
            try check()
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                e?.flags = []
                e?.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: piece)
                post(e)
            }
            piece = []
            usleep(8_000)
        }
        for c in text {
            let units = Array(String(c).utf16)
            if alone || piece.count + units.count > 16 { try flush() }
            piece += units
        }
        try flush()
    }
    private func scroll(
        _ s: Scroll, _ times: Int, _ e: Element?, _ ref: AXUIElement?, _ t: Ticket,
        _ check: () throws -> Void
    ) throws {
        let window = t.snapshot.bounds
        let area = e.map { $0.rect.intersection(window) } ?? window
        guard !area.isEmpty else { throw Problem.stale }
        let center = CGPoint(x: area.midX, y: area.midY)
        if let ref, let bar = element(ref, s.y != 0 ? "AXVerticalScrollBar" : "AXHorizontalScrollBar"),
            let start = reading(bar)
        {
            let extent = (value(ref, "AXContents") as? [AXUIElement])?.first.flatMap(frame)
            if let expected = Position.scroll(
                s, times: times, from: start, viewport: s.y != 0 ? area.height : area.width,
                document: extent.map { Double(s.y != 0 ? $0.height : $0.width) })
            {
                position = (t.nonce, bar, expected)
                if case .target(let goal, _) = expected {
                    if expected.accepts(start) { return }
                    try check()
                    switch AXUIElementSetAttributeValue(bar, "AXValue" as CFString, goal as CFNumber) {
                    case .success, .cannotComplete: return
                    default:
                        // Wheel acceleration is app dependent. Require movement in the requested direction.
                        if s.percent != 0 {
                            position = (t.nonce, bar, .move(from: start, direction: s.y != 0 ? s.y : s.x))
                        }
                    }
                }
            }
        }
        try check()
        guard let top = hit(center, for: t.snapshot.pid), process(top) == t.snapshot.pid else {
            throw Problem.denied
        }
        mouse(.mouseMoved, center)
        usleep(10_000)
        let reach = s.y != 0 ? area.height : area.width
        let step = s.percent == 0 ? 20_000 : Int32(max(10, reach * Double(s.percent) / 100))
        for _ in 0..<(s.percent == 0 ? 8 : times) {
            try check()
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -Int32(s.y) * step,
                wheel2: -Int32(s.x) * step, wheel3: 0)
            event?.location = CGPoint(x: area.midX, y: area.midY)
            post(event)
            usleep(s.percent == 0 ? 30_000 : 60_000)
        }
    }

    // MARK: What happened

    /// Watches for a reaction. This only observes and never repeats the action.
    public func settle(_ t: Ticket, _ before: Int, limit: Double = 1.5) async -> Echo {
        let deadline = now() + limit
        if let position, position.ticket == t.nonce {
            repeat {
                if let current = reading(position.ref), position.expected.accepts(current) {
                    cache = nil
                    return .changed
                }
                try? await Task.sleep(nanoseconds: 40_000_000)
            } while now() < deadline && !Task.isCancelled
            return .silent
        }
        let ref = reviewed?.ticket == t.nonce ? reviewed?.ref : nil
        if let ref, let e = t.plan.target, t.plan.action.op == .press,
            Facts.toggles.contains(e.role), !e.state.isEmpty
        {
            repeat {
                if let state = Facts(ref)?.state, !state.isEmpty, state != e.state {
                    cache = nil
                    return .changed
                }
                try? await Task.sleep(nanoseconds: 40_000_000)
            } while now() < deadline && !Task.isCancelled
            return .silent
        }
        if t.plan.action.op == .focus { return .changed } // focus() already checked the AX focus.
        var echo = Echo.silent
        repeat {
            if version != before {
                echo = .responded
            } else if NSWorkspace.shared.frontmostApplication?.processIdentifier != t.snapshot.pid {
                echo = .responded
            }
            if echo != .silent { break }
            try? await Task.sleep(nanoseconds: 25_000_000)
        } while now() < deadline && !Task.isCancelled
        guard !Task.isCancelled, !IsSecureEventInputEnabled() else { return .silent }
        // Not every change is announced, so compare the window itself before calling it silent.
        if echo == .silent, let window, let bounds = frame(window).map(visible), !bounds.isEmpty,
            t.snapshot.window != 0
        {
            func look(_ list: [Element]) -> [String] {
                list.filter { $0.path.isEmpty }.map {
                    "\($0.role)|\($0.names)|\($0.state)|\($0.enabled)|\($0.rect)"
                }
            }
            let new = read(AXUIElementCreateApplication(t.snapshot.pid), window, t.snapshot.pid, bounds)
            if look(new.elements) != look(t.snapshot.elements) { return .responded }
        }
        if echo == .silent {
            let app = AXUIElementCreateApplication(t.snapshot.pid)
            if let w = element(app, "AXFocusedWindow"), let window, !CFEqual(w, window) { echo = .responded }
            // What people type is not part of the window that was read. Here it only matters that it arrived.
            if t.plan.action.op == .type, let field = element(app, "AXFocusedUIElement"),
                value(field, "AXSubrole") as? String != "AXSecureTextField",
                (value(field, "AXValue") as? String)?.contains(t.plan.action.text ?? "") == true
            {
                echo = .responded
            }
        }
        if echo != .silent {
            // Let a burst of changes pass, so the next step sees the finished window.
            var seen = version
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 60_000_000)
                if version == seen || Task.isCancelled { break }
                seen = version
            }
        }
        return echo
    }
    public var changes: Int { version }
}

/// Key positions on a US keyboard, which macOS uses for shortcuts.
enum Keys {
    static let codes: [String: CGKeyCode] = {
        var out: [String: CGKeyCode] = [
            "return": 36, "tab": 48, "space": 49, "delete": 51, "forwarddelete": 117, "escape": 53,
            "left": 123, "right": 124,
            "down": 125, "up": 126, "home": 115,
            "end": 119, "pageup": 116, "pagedown": 121, "=": 24, "-": 27, "[": 33, "]": 30, ";": 41, "'": 39,
            ",": 43, ".": 47, "/": 44,
            "\\": 42, "`": 50, "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98,
            "f8": 100, "f9": 101, "f10": 109,
            "f11": 103, "f12": 111,
        ]
        for (c, n) in zip("asdfhgzxcv", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]) { out[String(c)] = CGKeyCode(n) }
        for (c, n) in zip("bqweryt123465", [11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23]) {
            out[String(c)] = CGKeyCode(n)
        }
        for (c, n) in zip("9780oupiljknm", [25, 26, 28, 29, 31, 32, 35, 34, 37, 38, 40, 45, 46]) {
            out[String(c)] = CGKeyCode(n)
        }
        return out
    }()
    static let names = Dictionary(codes.filter { $0.key.count > 1 }.map { ($0.value, $0.key) }) { a, _ in a }
    static let function = Set(
        (1...12).map { "f\($0)" } + ["home", "end", "pageup", "pagedown", "forwarddelete"])
}
