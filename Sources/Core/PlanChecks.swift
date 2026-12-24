import Foundation

extension Plan {
    /// A valid control or shortcut can still mean the opposite of the request.
    func conflicts(with words: String) -> Bool {
        let k = key(words)
        let latin = " " + k.split(whereSeparator: \.han).joined(separator: " ") + " "
        func mentions(_ names: [String]) -> Bool {
            names.contains { $0.first?.han == true ? k.contains($0) : latin.contains(" \($0) ") }
        }
        let opening = mentions(["打开", "开启", "启用", "open", "turn on", "enable"])
        let closing = mentions(["关闭", "关掉", "退出", "停用", "close", "quit", "turn off", "disable"])
        if action.op == .open && closing && !opening { return true }
        if (closes || action.op == .quit) && opening && !closing { return true }
        if let chord = action.chord {
            switch chord.key {
            case "volumeup", "volumedown":
                let up = mentions(["调大", "调高", "大声", "增大", "音量加", "大一点", "声音大", "音量大",
                                   "提高音量", "加大", "大点声", "louder", "volume up", "increase volume",
                                   "increase the volume", "turn up", "turn it up", "raise the volume"])
                let down = mentions(["调小", "调低", "小声", "减小", "音量减", "小一点", "声音小", "音量小",
                                     "降低音量", "降低声音", "小点声", "quieter", "softer", "volume down",
                                     "lower volume", "lower the volume", "turn down", "turn it down"])
                return chord.key == "volumeup" ? !up || down : !down || up
            case "brighter": return mentions(["调暗", "暗点", "暗一", "降低亮度", "亮度调低", "dimmer", "brightness down"])
            case "darker": return mentions(["调亮", "亮点", "亮一", "增加亮度", "亮度调高", "brighter", "brightness up"])
            case "mute": return mentions(["取消静音", "关闭静音", "恢复声音", "unmute"])
            case "unmute": return mentions(["静音", "mute"]) && !mentions(["取消静音", "关闭静音", "恢复声音", "unmute"])
            case "play": return mentions(["暂停", "停止播放", "pause"])
            default: break
            }
        }
        if let scroll = action.scroll {
            if scroll.y > 0 { return mentions(["向上", "往上", "顶部", "scroll up", "page up"]) }
            if scroll.y < 0 { return mentions(["向下", "往下", "底部", "scroll down", "page down"]) }
        }
        if [.press, .doubleClick].contains(action.op), let target {
            if target.kind == .toggle && opening != closing {
                if opening && target.state == "1" || closing && target.state == "0" { return true }
            }
            let later = ["稍后再看", "稍后观看", "watch later"]
            let favorite = ["收藏", "favorite", "favourite", "bookmark"]
            let labels = target.names.map(key)
            func named(_ terms: [String]) -> Bool {
                labels.contains { label in terms.contains(where: label.contains) }
            }
            if mentions(later) != mentions(favorite) {
                return mentions(later) ? named(favorite) && !named(later) : named(later) && !named(favorite)
            }
        }
        return false
    }

    /// Preserve literal dictation. Search terms can omit filler, but never digits or their separators.
    func matchesContent(in words: String) -> Bool {
        guard let text = action.text else { return false }
        if action.harmless, action.op == .type, target == nil, Sum.of(text) != nil { return true }
        // Allow composition and paraphrasing. Preserve explicit quotes and numeric identifiers.
        if action.op == .type && !action.submit &&
            !words.contains(where: { $0.isNumber && !$0.han }) && !words.contains(where: { "「“‘\"".contains($0) }) {
            return true
        }
        let literals = Reader.typing(words).compactMap { ask -> String? in
            guard case .type(let value, _, _) = ask else { return nil }
            return value
        }
        if !literals.isEmpty {
            return literals.contains(text) || (words.contains("打字说") && literals.contains("说" + text))
        }
        if action.op == .type && !action.submit {
            return words.hasSuffix(text) && words.filter(\.isNumber) == text.filter(\.isNumber)
        }
        for case .search(let value, _) in Reader.search(words) {
            for (open, close) in [("「", "」"), ("“", "”"), ("\"", "\"")]
            where value.hasPrefix(open) && value.hasSuffix(close) && value.count > 2 {
                return text == value.dropFirst().dropLast()
            }
        }
        let source = key(words).filter(\.word)
        let data = key(text).filter(\.word)
        guard !data.isEmpty else { return false }
        if words.contains(where: \.isNumber) || text.contains(where: \.isNumber) {
            return words.contains(text) && words.filter(\.isNumber) == text.filter(\.isNumber)
        }
        var remaining = source[...]
        for c in data {
            guard let i = remaining.firstIndex(of: c) else { return false }
            remaining = remaining[remaining.index(after: i)...]
        }
        return true
    }

    enum AddressDecision { case allow, ask, reject }

    /// A spoken brand authorizes its homepage only. A path or query must be given verbatim.
    static func addressDecision(_ url: URL, in words: String) -> AddressDecision {
        guard let host = url.host()?.lowercased() else { return .reject }
        let explicit = words.split { $0.isWhitespace || $0.han || "，。「」“”<>".contains($0) }
            .compactMap { Plan.address(String($0)) }
        if !explicit.isEmpty { return explicit.contains(url) ? .allow : .reject }
        guard url.scheme == "https", url.path.isEmpty || url.path == "/", url.query == nil,
              url.fragment == nil, url.port == nil, url.password() == nil else { return .reject }
        let sites = [
            "wikipedia.org": ["维基百科", "wikipedia"], "bilibili.com": ["哔哩哔哩", "b站", "bilibili"],
            "github.com": ["github"], "apple.com": ["苹果", "apple"], "google.com": ["谷歌", "google"],
            "youtube.com": ["油管", "youtube"], "baidu.com": ["百度", "baidu"],
        ]
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let request = key(words)
        let tokens = Set(request.split { $0.han || $0.isWhitespace }.map(String.init))
        let matches = sites.filter { site in
            site.value.contains { name in
                name.contains(where: \.han) ? request.contains(name) : tokens.contains(name)
            }
        }
        if matches.isEmpty { return .ask }
        return matches[domain] == nil ? .reject : .allow
    }
}
