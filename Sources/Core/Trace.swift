import Foundation

/// Writes down what the flow saw and decided, for reading afterwards. Only used when tracing is on.
enum Trace {
    /// Everything that was read from the window, before anything is left out for the model.
    static func screen(_ w: World) -> String {
        let s = w.snapshot
        guard !s.secret else { return "SCREEN not read, a password is being typed" }
        var lines = [
            "SCREEN \(w.front?.label ?? "?")「\(s.title)」 controls=\(s.elements.count) offscreen=\(s.hidden.count) "
                + "menu=\(w.menu.elements.count) apps=\(w.apps.elements.count) partial=\(s.partial) loading=\(s.loading)"
        ]
        lines += (s.elements + s.hidden).map { "  " + element($0, focus: $0.id == s.focus) }
        return lines.joined(separator: "\n")
    }
    static func element(_ e: Element, focus: Bool = false) -> String {
        guard !e.secure else { return "#\(e.id) \(e.role) (password field)" }
        let r = e.rect
        var text = "#\(e.id) in #\(e.parent) \(e.role)"
        text += e.names.isEmpty ? " (no name)" : " 「\(e.names.map(flat).joined(separator: " | "))」"
        if !r.isEmpty { text += " at \(Int(r.midX)),\(Int(r.midY)) size \(Int(r.width))x\(Int(r.height))" }
        if !e.state.isEmpty { text += " state=\(e.state)" }
        if !e.active { text += " readonly" }
        if !e.enabled { text += " disabled" }
        if e.hidden { text += " offscreen" }
        if focus { text += " FOCUS" }
        return text
    }
    /// What the model can choose from, and the named controls that it does not get to see.
    static func offered(_ scene: Scene, _ w: World) -> String {
        let kept = Set(scene.targets.map(\.element.id))
        let named = w.snapshot.elements.filter { !$0.secure && $0.place == .window && !$0.label.isEmpty }
        let missing = named.filter { !kept.contains($0.id) }
        var text = "OFFERED \(scene.targets.count) of \(named.count) named controls to the model"
        if !missing.isEmpty {
            text += "\n  left out, as duplicates or for lack of room:"
            text += missing.map { "\n    \($0.active ? "" : "(text) ")\(flat($0.label))" }.joined()
        }
        return text
    }
    static func outcome(_ o: Outcome?) -> String {
        switch o {
        case nil: return "nothing, the words were not a request"
        case .act(let p): return "act: " + plan(p)
        case .say(let text): return "say: \(text)"
        case .choose(let list): return "choose from \(list.count):" + list.map { "\n    " + plan($0) }.joined()
        case .blocked(let why): return "blocked: \(why)"
        case .unknown(let miss): return "unknown: no match for「\(miss.name)」"
        }
    }
    static func plan(_ p: Plan) -> String {
        var text = "\(p.action.op.rawValue)「\(p.words)」 \(p.sure ? "exact" : "guess")"
        if p.grave { text += " needs-confirmation" }
        if let e = p.target, e.place == .window { text += " target " + element(e) }
        if let e = p.to { text += " → " + element(e) }
        return text
    }
    private static func flat(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
    }
}
