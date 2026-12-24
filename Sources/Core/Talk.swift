import Foundation

/// What was said lately, and what was really done about it, in the form that the model reads:
/// 打开地图然后搜一下医院【已做完：open Maps，画面变了】. The marks come from the program, never from the model.
struct Talk {
    private struct Turn { var words: String, marks = [String](), at: Double }
    private var turns = [Turn]()
    /// This much is enough to know what 那个 is. With seven finished requests in front of it, the model lost sight of
    /// the new one.
    private static let room = 100, most = 2
    /// Afterwards it is about something else.
    private static let memory = 600.0
    /// Words that led to nothing may be the first half of a sentence, but not for long.
    private static let half = 8.0

    /// The words of the request that is being worked on.
    var request: String { turns.last?.words ?? "" }

    mutating func begin(_ words: String, at t: Double = now()) {
        turns = kept(t) + [Turn(words: words, at: t)]
    }
    /// A step was carried out. What came of it is known a moment later.
    mutating func did(_ step: String, at t: Double = now()) { mark("【已做完：\(Talk.short(step))，画面变了】", t) }
    mutating func saw(_ effect: String) {
        guard let n = turns.indices.last, let old = turns[n].marks.last, old.hasSuffix("，画面变了】") else { return }
        turns[n].marks[turns[n].marks.count - 1] = old.replacingOccurrences(of: "，画面变了】", with: "，\(effect)】")
    }
    mutating func failed(_ step: String, _ why: String, at t: Double = now()) {
        mark("【没做成：\(Talk.short(step))，\(why)】", t)
    }
    /// It was answered or refused, so nobody should come back to it.
    mutating func drop() { if turns.last?.marks.isEmpty == true { turns.removeLast() } }
    private mutating func mark(_ text: String, _ t: Double) {
        guard let n = turns.indices.last else { return }
        turns[n].marks.append(text)
        turns[n].at = t
    }
    /// For the request that has begun.
    var text: String {
        guard let last = turns.last else { return "" }
        return Talk.before(last.words, Array(turns.dropLast())) + Talk.line(last)
    }
    /// The same as if these words had just begun. They may still be spoken.
    func text(adding words: String, at t: Double = now()) -> String { Talk.before(words, kept(t)) + words }
    /// What came before only helps words that point back to it. In front of any other request it is a distraction,
    /// and the model did the old thing again.
    private static func before(_ words: String, _ past: [Turn]) -> String {
        let k = key(words)
        let refers = pointing.contains { $0.first!.han ? k.contains($0) : " \(k) ".contains(" \($0) ") }
        return (refers ? past : past.suffix(1).filter(\.marks.isEmpty)).map(line).joined()
    }
    private static let pointing = [
        "再", "继续", "接着", "还", "又", "刚", "这个", "那个", "它", "不是", "不对", "错", "对", "换", "另", "上一", "一点", "一些", "点儿", "恢复", "重新",
        "again", "more", "that", "it", "this", "no", "not", "another", "instead", "back", "last", "wrong",
    ]
    var lines: [String] { turns.filter { !$0.marks.isEmpty }.map(Talk.line) }

    private func kept(_ t: Double) -> [Turn] {
        var left = Talk.room
        var out = [Turn]()
        for (i, turn) in turns.enumerated().reversed() {
            let last = i == turns.count - 1
            guard t - turn.at < Talk.memory, !turn.marks.isEmpty || last && t - turn.at < Talk.half else { continue }
            left -= turn.words.count
            guard left >= 0, out.count < Talk.most else { break }
            out.append(turn)
        }
        return out.reversed()
    }
    private static func line(_ turn: Turn) -> String { turn.words + turn.marks.joined() }
    private static func short(_ step: String) -> String {
        // Brackets of a label would look like the end of the mark.
        step.filter { !"【】\n".contains($0) }.prefix(40).trimmingCharacters(in: .whitespaces)
    }
}

extension Plan {
    /// The plan the way the model would have written it, for steps that it did not choose itself.
    var step: String {
        let name = target.map { $0.label.isEmpty ? $0.called : $0.label } ?? ""
        let times = action.times > 1 ? " x\(action.times)" : ""
        switch action.op {
        case .press, .focus, .hover: return "click " + name
        case .doubleClick: return "double " + name
        case .rightClick: return "right " + name
        case .drag: return "drag \(name) → \(to?.label ?? "")"
        case .open: return "open " + name
        case .quit, .hide: return "quit " + name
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
