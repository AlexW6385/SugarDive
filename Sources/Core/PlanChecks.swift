import Foundation

extension Plan {
    /// Preserve literal payloads and identifiers while allowing the model to paraphrase.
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
        let data = key(text).filter(\.word)
        guard !data.isEmpty else { return false }
        func digits(_ value: String) -> String { value.filter { $0.isNumber && !$0.han } }
        return digits(words) == digits(text)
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
