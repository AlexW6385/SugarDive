import Foundation

/// Only speech extends the period for speculative screen reads.
public struct PreloadWindow {
    public private(set) var lastVoice: Double?
    public init() {}
    public mutating func heard(at time: Double) { lastVoice = time }
    public func active(at time: Double) -> Bool {
        guard let lastVoice else { return false }
        return time - lastVoice < 20
    }
}

/// One user request and the attempts made for it. Earlier turns live in SpeechWindow.
struct Talk {
    private(set) var id = UUID()
    private(set) var request = ""
    private(set) var performed = false
    private(set) var steps: [String] = []
    // A rejected answer was never shown or executed. Only the next decision needs the hint.
    var rejectedReply = false
    var progress: [String] {
        rejectedReply ? steps + ["未完成 say，未执行操作。若要求操作，请直接选工具"] : steps
    }

    mutating func begin(_ words: String, id: UUID) {
        self = Talk()
        self.id = id
        request = words
    }

    mutating func did(_ step: String) {
        performed = true
        steps.append("已执行 " + step)
    }

    mutating func saw(_ effect: String) {
        guard !effect.isEmpty, let n = steps.indices.last else { return }
        steps[n] += "，" + effect
    }

    mutating func failed(_ step: String, _ why: String) {
        steps.append("未完成 " + String(step.prefix(72)) + "，" + why)
    }
}

/// Keep five complete prior utterances plus the request currently being decided.
/// The live preview has a separate display limit.
struct SpeechWindow {
    private struct Segment {
        let id: UUID
        let words: String
        var status = ""
        var line: String { "「\(words)」" + (status.isEmpty ? "" : "【\(status)】") }
    }
    private static let historyLimit = 5
    private var segments = [Segment]()
    private var draft = ""
    var latest: UUID { segments.last?.id ?? UUID() }
    mutating func update(_ words: String) { draft = String(words.suffix(100)) }
    mutating func commit(_ words: String) {
        draft = ""
        guard !words.isEmpty else { return }
        segments.append(Segment(id: UUID(), words: words))
        if segments.count > Self.historyLimit + 1 { segments.removeFirst() }
    }
    var live: String {
        String((segments.map(\.words).joined() + draft).suffix(100))
    }
    func history(excluding id: UUID? = nil) -> [String] {
        segments.filter { $0.id != id }.suffix(Self.historyLimit).map(\.line)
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
        segments[i].status = status
    }
    mutating func remember(_ talk: Talk, result: String = "", reply: Bool = false) {
        var entries = talk.steps
        if !result.isEmpty {
            if reply {
                entries.append((talk.performed ? "回复：" : "仅回复，未执行操作：") + result)
            } else {
                entries.append((talk.performed ? "结果：" : "未执行操作：") + result)
            }
        }
        mark(talk.id, entries.joined(separator: "；"))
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
        case .brightness: return "brightness " + (action.text ?? "") + "%"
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
        if echo == .responded { return "" }
        if action.op == .brightness { return "亮度已核实" }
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
