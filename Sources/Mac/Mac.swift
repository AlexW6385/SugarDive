import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Core

public let synthetic: Int64 = 0x53_7567_6172
public final class Interlock {
    private let lock = NSLock()
    private var current = 0
    public init() {}
    public func update(_ epoch: Int) { lock.withLock { current = epoch } }
    public func check(_ epoch: Int) throws {
        try lock.withLock { guard current == epoch else { throw Problem.stale } }
    }
}
private func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, key as CFString, &value) == .success else { return nil }
    return value
}
private func element(_ e: AXUIElement, _ key: String) -> AXUIElement? {
    guard let v = attr(e, key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
private func rect(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, "AXPosition"), let s = attr(e, "AXSize"), CFGetTypeID(p) == AXValueGetTypeID(),
        CFGetTypeID(s) == AXValueGetTypeID()
    else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size)
    else { return nil }
    return CGRect(origin: point, size: size)
}
private func secure(_ e: AXUIElement) -> Bool {
    let role = attr(e, "AXSubrole") as? String ?? ""
    return role.contains("Secure") || (attr(e, "AXProtectedContent") as? Bool) == true
}
private func label(_ e: AXUIElement) -> String {
    for key in ["AXTitle", "AXDescription", "AXPlaceholderValue"] {
        if let text = attr(e, key) as? String, !text.isEmpty { return String(text.prefix(70)) }
    }
    return ""
}
private func state(_ e: AXUIElement) -> String {
    if attr(e, "AXSelected") as? Bool == true { return "selected" }
    if let bar = element(e, "AXVerticalScrollBar"), let v = attr(bar, "AXValue") as? NSNumber {
        return v.stringValue
    }
    if ["AXCheckBox", "AXRadioButton", "AXDisclosureTriangle"].contains(attr(e, "AXRole") as? String ?? "") {
        return (attr(e, "AXValue") as? NSNumber)?.stringValue ?? ""
    }
    return ""
}
private func hit(_ point: CGPoint) throws -> AXUIElement {
    for attempt in 0..<10 {
        if attempt > 0 { usleep(20_000) }
        var e: AXUIElement?
        guard
            AXUIElementCopyElementAtPosition(
                AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &e) == .success, let e
        else { throw Problem.denied }
        var owner: pid_t = 0
        // The highlight stays on screen briefly after it is ordered out. Wait for it instead of
        // reporting the target as covered. The control panel itself still counts as cover.
        if AXUIElementGetPid(e, &owner) == .success, owner == getpid() { continue }
        return e
    }
    throw Problem.denied
}
private func inside(_ child: AXUIElement, _ parent: AXUIElement) -> Bool {
    var e: AXUIElement? = child
    for _ in 0..<12 {
        guard let item = e, !secure(item) else { return false }
        if CFEqual(item, parent) { return true }
        e = element(item, "AXParent")
    }
    return false
}
private func front() throws -> (AXUIElement, AXUIElement, pid_t) {
    guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid()
    else { throw Problem.denied }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.15)
    guard let w = element(app, "AXFocusedWindow"), !secure(w),
        element(app, "AXFocusedUIElement").map(secure) != true
    else { throw Problem.denied }
    return (app, w, pid)
}
public actor Desktop {
    private var refs = [Int: AXUIElement](), window: AXUIElement?, focus: AXUIElement?, serial = 0,
        windowID = 0
    private var observer: AXObserver?, observed: pid_t = 0, version = 0, cache: Snapshot?
    private var destinations = [Int: AXUIElement]()
    private var protected = false
    // Why the last review refused a target. Holds roles and owners only, never names or text.
    public private(set) var trace = "none"
    public init() {}
    public func clear() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observed = 0
        refs = [:]
        destinations = [:]
        window = nil
        focus = nil
        cache = nil
        version += 1
    }
    public func waitForChange(_ original: Int) async throws {
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds: 20_000_000)
            if version != original { return }
        }
    }
    func invalidate() {
        version += 1
        cache = nil
    }
    func watch(_ app: AXUIElement, _ pid: pid_t) {
        if observed == pid { return }
        clear()
        var o: AXObserver?
        guard
            AXObserverCreate(
                pid,
                { _, _, _, context in
                    guard let context else { return }
                    let desktop = Unmanaged<Desktop>.fromOpaque(context).takeUnretainedValue()
                    Task { await desktop.invalidate() }
                }, &o) == .success, let o
        else { return }
        observed = pid
        observer = o
        for key in [
            "AXFocusedUIElementChanged", "AXFocusedWindowChanged", "AXUIElementDestroyed", "AXLayoutChanged",
            "AXValueChanged", "AXWindowMoved", "AXWindowResized",
        ] {
            AXObserverAddNotification(o, app, key as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
    }
    public func observe(cached: Bool = false, limit: Int = 300, onlyPID: pid_t? = nil) throws -> Snapshot {
        if let onlyPID, NSWorkspace.shared.frontmostApplication?.processIdentifier != onlyPID {
            throw Problem.stale
        }
        let (app, w, pid) = try front()
        guard onlyPID == nil || pid == onlyPID else { throw Problem.stale }
        watch(app, pid)
        let display = CGMainDisplayID()
        guard let bounds = rect(w), CGDisplayBounds(display).contains(bounds), !bounds.isEmpty else {
            throw Problem.denied
        }
        if cached, let cache, let window, CFEqual(window, w), cache.bounds == bounds, now() - cache.time < 0.7
        {
            return cache
        }
        if window == nil || !CFEqual(window!, w) { windowID += 1 }
        serial += 1
        refs = [:]
        destinations = [:]
        window = w
        focus = element(app, "AXFocusedUIElement")
        protected = false
        var queue = [(w, 0)]
        var i = 0
        var items = [Element]()
        var focused: Int?
        let start = now()
        while i < queue.count && i < limit && now() - start < (limit > 300 ? 0.4 : 0.1) {
            let (e, parent) = queue[i]
            i += 1
            if secure(e) {
                protected = true
                continue
            }
            guard let role = attr(e, "AXRole") as? String, attr(e, "AXHidden") as? Bool != true else {
                continue
            }
            var container = parent
            if let r = rect(e), bounds.contains(r), r.width > 2, r.height > 2,
                attr(e, "AXEnabled") as? Bool != false
            {
                var names: CFArray?
                AXUIElementCopyActionNames(e, &names)
                let actions = names as? [String] ?? []
                var verbs = [Op]()
                if actions.contains("AXPress") { verbs.append(.press) }
                if actions.contains("AXShowMenu") { verbs.append(.showMenu) }
                if role == "AXScrollArea" { verbs.append(.scroll) }
                var writable: DarwinBoolean = false
                if AXUIElementIsAttributeSettable(e, "AXFocused" as CFString, &writable) == .success
                    && writable.boolValue
                {
                    verbs.append(.focus)
                }
                if let focus, CFEqual(e, focus) {
                    focused = i
                    verbs += [.key, .hotkey]
                    if ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) { verbs.append(.typeText) }
                }
                let title = label(e)
                if !verbs.isEmpty || (!title.isEmpty && role != "AXWindow") {
                    verbs += [.move, .click, .doubleClick, .rightClick, .drag]
                    refs[i] = e
                    container = i
                    items.append(Element(i, role, title, r, verbs, parent: parent, state: state(e)))
                }
            }
            if queue.count < limit + 1,
                let kids = (attr(e, "AXVisibleChildren") ?? attr(e, "AXChildren")) as? [AXUIElement]
            {
                queue += kids.prefix(limit + 1 - queue.count).map { ($0, container) }
            }
        }
        let s = Snapshot(
            serial, items, pid: pid, window: windowID, display: display, version: version, focus: focused,
            partial: i < queue.count, bounds: bounds, time: start)
        cache = s
        return s
    }
    // Additional windows may supply only a visible drop endpoint in the same process.
    public func dropTargets(_ s: Snapshot) throws -> Snapshot {
        try identity(s)
        let (app, source, pid) = try front()
        guard pid == s.pid, let windows = attr(app, "AXWindows") as? [AXUIElement] else { return s }
        var enriched = s
        var index = 5000
        let deadline = now() + 0.3
        for w in windows where !CFEqual(w, source) && !secure(w) {
            guard let frame = rect(w), CGDisplayBounds(s.display).contains(frame),
                attr(w, "AXMinimized") as? Bool != true
            else { continue }
            var queue = [w]
            var i = 0
            while i < queue.count && i < 160 && now() < deadline {
                let e = queue[i]
                i += 1
                guard !secure(e), attr(e, "AXHidden") as? Bool != true else { continue }
                if i > 1, let r = rect(e), frame.contains(r), r.width > 2, r.height > 2,
                    let role = attr(e, "AXRole") as? String, attr(e, "AXEnabled") as? Bool != false
                {
                    let name = label(e)
                    if !name.isEmpty, let top = try? hit(CGPoint(x: r.midX, y: r.midY)), inside(top, e),
                        inside(e, w)
                    {
                        refs[index] = e
                        destinations[index] = w
                        enriched.dropBounds[index] = frame
                        enriched.elements.append(Element(index, role, name, r, [.drag], state: state(e)))
                        index += 1
                    }
                }
                if queue.count < 160, let children = attr(e, "AXChildren") as? [AXUIElement] {
                    queue += children.prefix(160 - queue.count)
                }
            }
        }
        return enriched
    }
    public func allowPixels(_ s: Snapshot) -> Bool { !protected && s.id == serial && !s.partial }
    public func bind(_ s: Snapshot, _ items: [Element]) throws -> Snapshot {
        try identity(s)
        var copy = s
        copy.elements = []
        for item in items where s.bounds.contains(item.center) {
            guard let e = try? hit(item.center), inside(e, window!) else { continue }
            refs[item.id] = e
            copy.elements.append(item)
        }
        return copy
    }
    // After an action the version and focus are expected to change, so only the window must match.
    private func identity(_ s: Snapshot, acted: Bool = false) throws {
        let (app, w, pid) = try front()
        guard s.id == serial, acted || version == s.version, s.display == CGMainDisplayID(), s.pid == pid, let window,
            CFEqual(w, window), rect(w) == s.bounds
        else { throw Problem.stale }
        if acted { return }
        let current = element(app, "AXFocusedUIElement")
        if let focus {
            guard let current, CFEqual(focus, current) else { throw Problem.stale }
        } else if current != nil {
            throw Problem.stale
        }
    }
    public func review(_ t: Ticket) throws -> Snapshot {
        let s = t.snapshot
        try identity(s)
        for id in [t.action.target, t.action.to].compactMap({ $0 }) {
            let owner = destinations[id] ?? window!
            if let bounds = s.dropBounds[id] {
                guard id == t.action.to, rect(owner) == bounds, !secure(owner) else { throw Problem.stale }
            }
            let clicks = [Op.click, .rightClick, .doubleClick].contains(t.action.op)
            if let e = refs[id], let item = s.get(id) {
                trace = "nothing hit"
                let top = try hit(clicks ? item.aim : item.center)
                var pid: pid_t = 0
                AXUIElementGetPid(top, &pid)
                trace =
                    "hit \(attr(top, "AXRole") as? String ?? "?") sameProcess=\(pid == s.pid) inTarget=\(inside(top, e)) inWindow=\(inside(e, owner)) enabled=\(attr(e, "AXEnabled") as? Bool ?? true)"
            }
            guard let e = refs[id], let item = s.get(id), !secure(e), attr(e, "AXEnabled") as? Bool != false,
                inside(try hit(clicks ? item.aim : item.center), e), inside(e, owner)
            else { throw Problem.denied }
            if item.role == "OCR" || item.role == "grid" {
                guard CFEqual(try hit(item.center), e) else { throw Problem.stale }
            }
            if item.role.hasPrefix("AX") {
                guard rect(e) == item.rect, label(e) == item.label, state(e) == item.state,
                    attr(e, "AXRole") as? String == item.role
                else { throw Problem.stale }
            }
        }
        return s
    }
    public func execute(_ t: Ticket, _ lock: Interlock) throws {
        let s = try review(t)
        let a = t.action
        guard let id = a.target, let e = refs[id], let p = s.get(id)?.center, now() - s.time < 15 else {
            throw Problem.stale
        }
        func check() throws {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == s.pid, AXIsProcessTrusted(),
                !IsSecureEventInputEnabled()
            else { throw Problem.denied }
            try lock.check(t.epoch)
        }
        func post(_ event: CGEvent?) {
            event?.setIntegerValueField(.eventSourceUserData, value: synthetic)
            event?.post(tap: .cghidEventTap)
        }
        func mouse(_ kind: CGEventType, _ pos: CGPoint, _ right: Bool = false, _ count: Int64 = 1) {
            let event = CGEvent(
                mouseEventSource: nil, mouseType: kind, mouseCursorPosition: pos,
                mouseButton: right ? .right : .left)
            event?.setIntegerValueField(.mouseEventClickState, value: count)
            post(event)
        }
        try check()
        switch a.op {
        case .press, .showMenu:
            guard
                AXUIElementPerformAction(e, (a.op == .press ? "AXPress" : "AXShowMenu") as CFString)
                    == .success
            else { throw Problem.unavailable }
        case .focus:
            guard AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue) == .success else {
                throw Problem.unavailable
            }
        case .move: mouse(.mouseMoved, p)
        case .scroll:
            mouse(.mouseMoved, p)
            try check()
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(a.amount!),
                wheel2: 0, wheel3: 0)
            event?.location = p
            post(event)
        case .drag:
            guard let end = s.get(a.to)?.center else { throw Problem.stale }
            try Trajectory.drag(
                from: p, to: end,
                check: {
                    usleep(12500)
                    try check()
                },
                post: { pos, first in
                    mouse(first ? .leftMouseDown : .leftMouseDragged, pos)
                }, release: { mouse(.leftMouseUp, $0) })
        case .click, .rightClick, .doubleClick:
            let right = a.op == .rightClick
            let p = s.get(id)!.aim
            // Arrive first and hold briefly, as a hand does. Controls can miss an instant press.
            mouse(.mouseMoved, p)
            usleep(20_000)
            for i in 1...(a.op == .doubleClick ? 2 : 1) {
                try check()
                mouse(right ? .rightMouseDown : .leftMouseDown, p, right, Int64(i))
                usleep(30_000)
                mouse(right ? .rightMouseUp : .leftMouseUp, p, right, Int64(i))
                usleep(20_000)
            }
        case .typeText, .key, .hotkey:
            let code: CGKeyCode =
                [
                    "return": 36, "tab": 48, "left": 123, "right": 124, "up": 126, "down": 125, "cmd+a": 0,
                    "cmd+f": 3,
                ][a.text!] ?? 0
            for down in [true, false] {
                let event = CGEvent(
                    keyboardEventSource: nil, virtualKey: a.op == .typeText ? 0 : code, keyDown: down)
                event?.flags = a.op == .hotkey ? .maskCommand : []
                if a.op == .typeText {
                    let chars = Array(a.text!.utf16)
                    event?.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: chars)
                }
                post(event)
            }
        default: throw Problem.invalid
        }
    }
    // Apps update at their own pace, so look a few times. This only observes and never repeats the action.
    public func verify(_ t: Ticket) async throws -> Bool {
        guard let id = t.action.target, let old = refs[id], let before = t.snapshot.get(id) else {
            return false
        }
        for attempt in 0..<4 {
            if attempt > 0 { try await Task.sleep(nanoseconds: 150_000_000) }
            if try changed(t, old, before) { return true }
        }
        return false
    }
    // Whether the app reported any change since the action. A plain button has no state of its own, so
    // this is a hint for the person and never counts as verified.
    public func responded(_ t: Ticket) -> Bool { observed == t.snapshot.pid && version != t.snapshot.version }
    private func changed(_ t: Ticket, _ old: AXUIElement, _ before: Element) throws -> Bool {
        if t.action.op == .drag, let dest = t.action.to, let ref = refs[dest],
            let previous = t.snapshot.get(dest)
        {
            try identity(t.snapshot, acted: true)
            let changed = state(ref)
            return !changed.isEmpty && changed != previous.state && rect(ref) == previous.rect
        }
        let fresh = try observe()
        guard fresh.same(t.snapshot) else { return false }
        if t.action.op == .move, let p = CGEvent(source: nil)?.location {
            return hypot(p.x - before.center.x, p.y - before.center.y) < 3
        }
        if t.action.op == .focus, let focus { return CFEqual(focus, old) }
        if [.press, .scroll, .click].contains(t.action.op),
            let item = fresh.elements.first(where: { refs[$0.id].map { CFEqual($0, old) } ?? false })
        {
            return item.state != before.state && !item.state.isEmpty
        }
        return false
    }
}
