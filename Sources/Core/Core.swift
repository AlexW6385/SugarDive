import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

public func now() -> Double { ProcessInfo.processInfo.systemUptime }
public enum Problem: Error { case invalid, stale, denied, unavailable, ambiguous }
public enum Phase: String {
    case idle, listening, planning, preview, executing, verifying, clarifying, paused
}
public enum Op: String, Codable, CaseIterable, Sendable {
    case press, focus, showMenu, click, doubleClick, rightClick, move, scroll, drag, typeText, key, hotkey,
        wait, observe, ask, done
}
public struct Element: Codable, Equatable, Sendable {
    public var id: Int, role: String, label: String, rect: CGRect, verbs: [Op], parent: Int, enabled: Bool,
        state: String
    public init(
        _ id: Int, _ role: String, _ label: String, _ rect: CGRect, _ verbs: [Op], parent: Int = 0,
        enabled: Bool = true, state: String = ""
    ) {
        self.id = id
        self.role = role
        self.label = String(label.prefix(70))
        self.rect = rect
        self.verbs = verbs
        self.parent = parent
        self.enabled = enabled
        self.state = state
    }
    public var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    // Where to click. A checkbox or radio button only responds on its box and title, which sit at the
    // leading edge, so the center of a stretched one is dead space.
    public var aim: CGPoint {
        guard ["AXCheckBox", "AXRadioButton"].contains(role) else { return center }
        return CGPoint(x: rect.minX + min(rect.width, rect.height) / 2, y: rect.midY)
    }
}
public struct Snapshot: Sendable {
    public var dropBounds: [Int: CGRect] = [:]
    public var id: Int, pid: Int32, window: Int, display: UInt32, version: Int, focus: Int?,
        elements: [Element], partial: Bool, bounds: CGRect, time: Double
    public init(
        _ id: Int, _ elements: [Element], pid: Int32 = 1, window: Int = 1, display: UInt32 = 1,
        version: Int = 0, focus: Int? = nil, partial: Bool = false,
        bounds: CGRect = CGRect(x: 0, y: 0, width: 1200, height: 800), time: Double = now()
    ) {
        self.id = id
        self.elements = elements
        self.pid = pid
        self.window = window
        self.display = display
        self.version = version
        self.focus = focus
        self.partial = partial
        self.bounds = bounds
        self.time = time
    }
    public func get(_ id: Int?) -> Element? { elements.first { $0.id == id } }
    public func same(_ s: Snapshot) -> Bool {
        pid == s.pid && window == s.window && display == s.display && bounds == s.bounds
    }
}
public struct Action: Codable, Equatable, Sendable {
    public var op: Op, target: Int?, to: Int?, text: String?, amount: Int?
    public init(_ op: Op, _ target: Int? = nil, to: Int? = nil, text: String? = nil, amount: Int? = nil) {
        self.op = op
        self.target = target
        self.to = to
        self.text = text
        self.amount = amount
    }
    public var json: String { String(decoding: try! JSONEncoder().encode(self), as: UTF8.self) }
    private static func separators(_ raw: String) -> Int {
        var quoted = false
        var escaped = false
        var count = 0
        for c in raw.utf8 {
            if escaped {
                escaped = false
                continue
            }
            if c == 92 { escaped = true }
            if c == 34 { quoted.toggle() }
            if c == 58 && !quoted { count += 1 }
        }
        return count
    }
    public static func parse(_ raw: String, choices: [String: Action] = [:]) throws -> Action {
        let data = Data(raw.utf8)
        guard data.count < 2048, let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            separators(raw) == obj.count
        else { throw Problem.invalid }
        if obj.count == 1, let key = obj["choice"] as? String, let a = choices[key] { return a }
        let a = try JSONDecoder().decode(Self.self, from: data)
        guard
            Set(obj.keys)
                == Set(
                    (try JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as! [String: Any]).keys)
        else { throw Problem.invalid }
        try a.check()
        return a
    }
    public func check() throws {
        let bare: [Op] = [.wait, .observe, .ask, .done]
        guard (target != nil) == !bare.contains(op), (target ?? 1) > 0,
            (to != nil) == (op == .drag), (amount != nil) == ([Op.scroll, .wait].contains(op)),
            (text != nil) == ([Op.typeText, .key, .hotkey].contains(op))
        else { throw Problem.invalid }
        switch op {
        case .scroll: guard (-900...900).contains(amount!), amount != 0 else { throw Problem.invalid }
        case .wait: guard (50...2000).contains(amount!) else { throw Problem.invalid }
        case .drag: guard to != target, to! > 0 else { throw Problem.invalid }
        case .typeText:
            guard !text!.isEmpty, text!.utf16.count <= 120,
                text!.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            else { throw Problem.invalid }
        case .key:
            guard ["return", "tab", "left", "right", "up", "down"].contains(text!) else {
                throw Problem.invalid
            }
        case .hotkey: guard ["cmd+a", "cmd+f"].contains(text!) else { throw Problem.invalid }
        default: break
        }
    }
    public func validate(_ s: Snapshot) throws {
        try check()
        for id in [target, to].compactMap({ $0 }) {
            guard let e = s.get(id), e.enabled, !e.role.lowercased().contains("secure"), !e.rect.isEmpty,
                (id == to ? (s.dropBounds[id] ?? s.bounds) : s.bounds).contains(e.center),
                s.dropBounds[id] == nil || id == to,
                id == to ? e.verbs.contains(.drag) : e.verbs.contains(op)
            else { throw Problem.denied }
        }
        if [.typeText, .key, .hotkey].contains(op), s.focus != target { throw Problem.denied }
    }
}
public struct Ticket: Sendable {
    public let epoch: Int, snapshot: Snapshot, action: Action, nonce: UUID
}
// All transitions run on the owning serial executor. Never suspend between claim and dispatch.
public struct Gate {
    public private(set) var epoch = 0, phase: Phase = .idle, history: [Op] = []
    private var nonce: UUID?, revisions: [Int: Int] = [:], latest = -1
    public init() {}
    public mutating func revoke(_ phase: Phase = .paused) {
        epoch += 1
        nonce = nil
        self.phase = phase
        if phase == .paused { history = [] }
    }
    public mutating func hear(_ id: Int, _ revision: Int) -> Bool {
        guard id >= latest, revision > revisions[id, default: -1] else { return false }
        latest = id
        revisions = [id: revision]
        revoke(.listening)
        return true
    }
    public mutating func offer(_ a: Action, _ s: Snapshot, _ expected: Int) throws -> Ticket {
        guard epoch == expected, phase == .planning, nonce == nil else { throw Problem.stale }
        try a.validate(s)
        guard a.target != nil else { throw Problem.invalid }
        let n = UUID()
        nonce = n
        phase = .preview
        return Ticket(epoch: epoch, snapshot: s, action: a, nonce: n)
    }
    public mutating func claim(
        _ t: Ticket, _ fresh: Snapshot, confirmed: Bool, auto: Bool = false, at: Double = now()
    ) throws {
        let s = t.snapshot
        let a = t.action
        guard phase == .preview, nonce == t.nonce, t.epoch == epoch, s.same(fresh),
            s.version == fresh.version, s.dropBounds == fresh.dropBounds,
            fresh.id == s.id, at - s.time <= 15, at >= s.time, s.focus == fresh.focus,
            fresh.get(a.target) == s.get(a.target), fresh.get(a.to) == s.get(a.to),
            confirmed || (auto && [.move, .scroll, .focus].contains(a.op))
        else { throw Problem.stale }
        try a.validate(fresh)
        nonce = nil
        phase = .executing
    }
    public mutating func sent() { phase = .verifying }
    public mutating func finish(_ op: Op, verified: Bool) {
        if verified { history = Array((history + [op]).suffix(3)) }
        revoke(verified ? .listening : .clarifying)
    }
}
public func visionRect(_ r: CGRect, in b: CGRect) -> CGRect {
    CGRect(
        x: b.minX + r.minX * b.width, y: b.minY + (1 - r.maxY) * b.height, width: r.width * b.width,
        height: r.height * b.height)
}
