import Foundation

/// One user request and the attempts made for it. Earlier turns live in TurnContext.
struct Talk {
    private(set) var id = UUID()
    private(set) var request = ""
    private(set) var steps: [String] = []

    mutating func begin(_ words: String, id: UUID) {
        self = Talk()
        self.id = id
        request = words
    }

    mutating func did(_ step: String) {
        steps.append("已执行 " + String(step.prefix(96)))
    }

    mutating func saw(_ effect: String) {
        guard let n = steps.indices.last else { return }
        steps[n] += "，" + effect
    }

    mutating func failed(_ step: String, _ why: String) {
        steps.append("未完成 " + String(step.prefix(72)) + "，" + why)
    }
}

/// ASR replaces its draft repeatedly. Pauses commit once, and only spoken characters
/// count against the window. Labels and action results are separate annotations.
struct SpeechWindow {
    private struct Segment {
        let id: UUID
        var words: String, status = ""
        var line: String { "「\(words)」" + (status.isEmpty ? "" : "【\(status)】") }
    }
    private var segments = [Segment]()
    private var draft = ""
    var latest: UUID { segments.last?.id ?? UUID() }
    mutating func update(_ words: String) { draft = String(words.suffix(100)) }
    mutating func commit(_ words: String) {
        update(words)
        guard !draft.isEmpty else { return }
        segments.append(Segment(id: UUID(), words: draft))
        draft = ""
        var space = 100
        for i in segments.indices.reversed() {
            segments[i].words = String(segments[i].words.suffix(space))
            space -= segments[i].words.count
            if space == 0 { segments.removeFirst(i); break }
        }
    }
    var live: String {
        String((segments.map(\.words).joined() + draft).suffix(100))
    }
    func history(excluding id: UUID? = nil) -> [String] {
        segments.filter { $0.id != id }.map(\.line)
    }
    func containsSearch(_ value: String) -> Bool {
        segments.dropLast().contains { segment in
            Reader.search(segment.words).contains { request in
                if case .search(let query, _) = request { return value == query }
                return false
            }
        }
    }
    mutating func mark(_ id: UUID, _ status: String) {
        guard let i = segments.lastIndex(where: { $0.id == id }) else { return }
        segments[i].status = String(status.prefix(100))
    }
    mutating func remember(_ talk: Talk, result: String = "") {
        var detail = talk.steps.suffix(2).joined(separator: "；")
        if !result.isEmpty { detail = String(detail.prefix(52)) + (detail.isEmpty ? "" : "；") + result }
        mark(talk.id, detail)
    }
}

extension Plan {
    /// The plan the way the model would have written it, for steps that it did not choose itself.
    var step: String {
        let name = target.map { $0.label.isEmpty ? $0.called : $0.label } ?? ""
        let times = action.times > 1 ? " x\(action.times)" : ""
        switch action.op {
        case .press: return "click " + name
        case .focus: return "focus " + name
        case .hover: return "hover " + name
        case .doubleClick: return "double " + name
        case .rightClick: return "right " + name
        case .drag: return "drag \(name) → \(to?.label ?? "")"
        case .open: return "open " + name
        case .quit: return "quit " + name
        case .hide: return "hide " + name
        case .key: return "key " + (action.chord?.written ?? "") + times
        case .type: return (action.submit ? "search " : "type ") + (action.text ?? "")
        case .volume: return "volume " + (action.text ?? "") + "%"
        case .web: return (Plan.address(action.text ?? "") == nil ? "search " : "go ") + (action.text ?? "")
        case .slide: return "slide \(name) → \(action.text ?? "")"
        case .scroll:
            guard let s = action.scroll else { return "scroll down" }
            if s.percent == 0 { return s.y < 0 ? "scroll top" : "scroll bottom" }
            return "scroll " + (s.x == 0 ? s.y < 0 ? "up" : "down" : s.x < 0 ? "left" : "right")
        }
    }
    /// What somebody would notice after it.
    func effect(_ echo: Echo) -> String {
        if echo == .silent { return "画面没变" }
        if echo == .responded { return "窗口有响应，结果未核实" }
        let k = action.chord?.key ?? ""
        if action.op == .volume { return "音量已核实" }
        if ["volumeup", "volumedown", "mute", "unmute"].contains(k) { return "音量变了" }
        if ["brighter", "darker"].contains(k) { return "亮度变了" }
        return action.op == .type && !action.submit ? "字打上了" : "画面变了"
    }
}
extension Chord {
    /// As the model writes it, such as cmd+t or volumeup.
    var written: String {
        let names = ["brighter": "brightnessup", "darker": "brightnessdown"]
        return (mods.contains(.control) ? "ctrl+" : "") + (mods.contains(.option) ? "option+" : "")
            + (mods.contains(.shift) ? "shift+" : "") + (mods.contains(.command) ? "cmd+" : "") + (names[key] ?? key)
    }
}
