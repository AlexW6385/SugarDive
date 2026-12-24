import Foundation

/// What the English recognizer made of the same sound. Both languages count the same: the recognizer that is
/// surer of its words goes first. In a first trial with a real voice English scored 0.65 to 0.98 on English and
/// the Chinese one 0.02 to 0.84, while on Chinese the English one heard nothing or scored 0.
public struct English: Equatable, Sendable {
    public var text: String
    /// The English recognizer was surer of its words than the Chinese one.
    public var surer: Bool
    /// How sure each recognizer was, from 0 to 1.
    public var score: Float, chinese: Float
    public init(_ text: String, surer: Bool = false, score: Float = 0, chinese: Float = 0) {
        self.text = text
        self.surer = surer
        self.score = score
        self.chinese = chinese
    }
    /// Both transcripts for the model, which can tell better than a rule which one makes sense. Nil when the
    /// English recognizer as good as heard nothing, as it does with Chinese.
    public func both(_ heard: String) -> String? {
        guard score >= 0.1, !text.isEmpty, key(text) != key(heard) else { return nil }
        func sure(_ n: Float) -> String { "\(Int((n * 100).rounded()))%" }
        return "同一句话的两种识别结果\n中文识别（把握 \(sure(chinese))）：\(heard)\n英文识别（把握 \(sure(score))）：\(text)"
    }

    private static let leads = Words.politeness.filter { $0.allSatisfy(\.isASCII) }.sorted { $0.count > $1.count }
    /// Chinese hardly ever sounds like one of these followed by something else.
    private static let clear = [
        "click", "double click", "right click", "open", "close", "scroll", "type", "search for", "look up", "find",
        "switch to", "go to", "go back", "turn on", "turn off", "play",
    ]
    /// 好像 sounds like how and 说 like show, so these need the recognizer to be sure as well.
    private static let short =
        Words.verbs.flatMap(\.1).filter { $0.allSatisfy(\.isASCII) } + [
            "search", "enter", "drag", "what", "why", "how", "where", "who", "which", "tell me", "is", "can",
        ]

    private var core: String {
        var k = key(text)
        while let lead = English.leads.first(where: { k.hasPrefix($0 + " ") }) {
            k = String(k.dropFirst(lead.count + 1))
        }
        return k
    }
    /// The person most likely spoke English. One word alone is too little to tell.
    public var leads: Bool { surer && key(text).split(separator: " ").count > 1 }
    /// Reads like something that is said to a computer in English.
    public var request: Bool {
        let k = core
        if Command.named[k] != nil || ["stop", "cancel"].contains(k) { return true }
        if English.clear.contains(where: { k.hasPrefix($0 + " ") }) { return true }
        return surer && English.short.contains { k.hasPrefix($0 + " ") }
    }
    /// 打开 from the Chinese transcript and Notion from the English one. Only names that exist here are taken.
    func mixed(_ chinese: [String], names: [String]) -> [String] {
        let words = " " + key(text) + " "
        let known = Set(names.filter { n in
            n.count >= 3 && n.allSatisfy(\.isASCII) && n.contains(where: \.isLetter)
        })
        let found = known.filter { words.contains(" " + key($0) + " ") }
        // The longest one, and only when nothing else fits as well.
        guard let longest = found.map(\.count).max() else { return [] }
        let best = Set(found.filter { $0.count == longest }.map(key))
        guard best.count == 1, let name = found.first(where: { key($0) == best.first! }) else { return [] }
        var out = [String]()
        for phrase in chinese.prefix(4) {
            guard let verb = ["切换到", "打开", "启动", "退出", "关闭", "点击", "双击", "点", "搜索"].first(where: phrase.hasPrefix),
                // A position or a second step would get lost.
                !["左", "右", "上", "下", "中间", "第", "最后", "然后", "再", "里"].contains(where: phrase.contains)
            else { continue }
            let whole = verb + name
            if !out.contains(whole) { out.append(whole) }
        }
        return out
    }
    /// Everything that may have been said, the likeliest first.
    public func joining(_ chinese: [String], names: [String]) -> [String] {
        var out = leads ? [text] + chinese.filter { $0 != text } : chinese
        for v in mixed(chinese, names: names) + (request ? [text] : []) where !out.contains(v) { out.append(v) }
        return out
    }
    /// What the English recognizer should expect.
    public static func expected(_ names: [String], apps: [String]) -> [String] {
        func latin(_ n: String) -> Bool {
            (2...36).contains(n.count) && n.allSatisfy(\.isASCII) && n.contains(where: \.isLetter)
        }
        var seen = Set<String>()
        let verbs = ["click", "open", "close", "switch to", "scroll down", "scroll up", "search for", "double click", "go back"]
        return Array((verbs + Array(apps.filter(latin).prefix(45)) + names.filter(latin)).filter {
            seen.insert($0.lowercased()).inserted
        }.prefix(100))
    }
}
