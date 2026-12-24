import Foundation

/// One bounded navigation task. All state here belongs to one user turn.
struct Goal {
    let request: String
    /// Both transcripts of it, when it was heard in two languages.
    var words: String?
    var deadline = now() + 75
    var attempts = Set<String>()
    var history = [String]()
    var observed = Set<String>()
    var pending = ""
    private(set) var lastTarget = ""
    private(set) var previousTitle = ""
    private(set) var retryUsed = false
    var failures = 0
    var steps = 0

    static func matches(_ text: String) -> Bool {
        let q = key(text)
        if q.hasPrefix("任务") || q.hasPrefix("task ") { return true }
        guard q.count >= 6, Reader.typing(text).isEmpty, !Reply.negated(text) else { return false }
        return ["找到", "帮我找", "找一下", "查一下", "我想看", "我想调", "找找", "哪里可以", "带我去",
                "find ", "show me ", "navigate to "].contains(where: q.contains)
            || (q.contains("里") && ["打开", "查看", "看看"].contains(where: q.contains))
    }

    static func signature(_ s: Snapshot) -> String {
        var h = Hasher()
        h.combine(s.pid)
        h.combine(s.title)
        for e in s.elements where !e.secure && e.place == .window && !e.hidden && !e.label.isEmpty {
            h.combine(e.label)
            h.combine(e.state)
            h.combine(e.rect.midY.rounded())
        }
        return String(h.finalize())
    }

    /// Completion needs a witness in the current UI, not a prediction or an unpressed link.
    func evidence(_ s: Snapshot, quote: String) -> String? {
        let proof = key(quote)
        guard proof.count >= 2, !s.secret, !s.loading, !s.title.isEmpty || !s.elements.isEmpty else { return nil }
        let candidates = [s.title] + s.elements.filter {
            !$0.hidden && !$0.secure && $0.place == .window && $0.path.isEmpty &&
            ($0.role == "AXHeading" || $0.state == "selected")
        }.map(\.label)
        guard !Self.loadFailed(s), !hasLaterTarget(than: proof, in: s),
              !isPartialSuffix(proof) else { return nil }
        return candidates.first { key($0).contains(proof) && Goal.score(request, proof) > 0 }
    }

    private func hasLaterTarget(than proof: String, in s: Snapshot) -> Bool {
        let q = key(request)
        guard let range = q.range(of: proof) else { return false }
        let before = q[..<range.lowerBound]
        let after = q[range.upperBound...]
        // English often puts the object before its container ("the details of ...").
        let object = [" for ", " of ", " in ", " under "].compactMap {
            before.range(of: $0, options: .backwards)?.lowerBound
        }.max().map { before[..<$0] }
        return s.elements.contains { element in
            guard element.active, !element.secure, !element.hidden, element.label.count >= 2,
                  element.state != "selected" else { return false }
            let label = key(element.label)
            return after.contains(label) || object?.contains(label) == true
        }
    }

    /// A bare category at the end of a compound noun is not sufficient evidence.
    private func isPartialSuffix(_ label: String) -> Bool {
        let q = key(request)
        guard q.hasSuffix(label), label.count <= 3 else { return false }
        let prefix = q.dropLast(label.count)
        return !prefix.isEmpty && !["的", "里", "中", "到", "看", "找", "打开", "查看", "进入", "任务", " "]
            .contains(where: prefix.hasSuffix)
    }

    static func loadFailed(_ s: Snapshot) -> Bool {
        s.elements.contains { e in
            guard !e.hidden, !e.secure, e.place == .window,
                  [.button, .text].contains(e.kind), e.label.count <= 36 else { return false }
            return networkError(key(e.label))
        }
    }

    private static func networkError(_ name: String) -> Bool {
        let failures = ["失败", "错误", "超时", "failed", "timeout", "error"]
        let network = ["网络", "连接", "加载", "页面", "network", "connect", "load", "page"]
        return network.contains(where: name.contains) && failures.contains(where: name.contains)
    }

    /// A changed title matching the final noun phrase is stronger than another model guess.
    func reached(_ s: Snapshot) -> Bool {
        let title = key(s.title)
        let q = key(request).replacingOccurrences(of: "的", with: "")
        guard steps > 0, !lastTarget.isEmpty, title.count >= 2, title.count <= 64,
              previousTitle != s.title, title.contains(key(lastTarget)), !s.loading, !s.secret,
              !hasLaterTarget(than: title, in: s) else { return false }
        return q.hasSuffix(title) && !isPartialSuffix(title) && !Self.loadFailed(s)
    }

    /// Only retry an explicitly failed load, once. Never retry a transaction.
    mutating func recovery(in scene: Scene) -> String? {
        guard steps > 0, !retryUsed else { return nil }
        let options = scene.targets.filter {
            let e = $0.element
            guard e.kind == .button, !e.hidden else { return false }
            let name = key(e.label)
            let retry = ["重试", "刷新", "重新加载", "retry", "reload", "try again"]
            return name.count < 36 && Self.networkError(name) && retry.contains(where: name.hasSuffix)
        }
        guard options.count == 1 else { return nil }
        retryUsed = true
        return "click " + options[0].name
    }

    func destinationAfterFailure(_ scene: Scene) -> String? {
        guard retryUsed else { return nil }
        let q = key(request)
        let options = scene.targets.filter { target in
            let e = target.element
            let name = key(e.label)
            return e.active && !e.hidden && [.button, .link, .row].contains(e.kind)
                && name.count >= 2 && !Self.networkError(name) && q.hasSuffix(name)
                && !isPartialSuffix(name) && !Plan(Action(.press), e).grave
        }
        return options.count == 1 ? options[0].name : nil
    }

    static func score(_ query: String, _ label: String) -> Int {
        let q = query.lowercased(), text = label.lowercased()
        guard text.count >= 2 else { return 0 }
        if q.contains(text) { return 100 + text.count }
        return Set(zip(text, text.dropFirst()).map { String([$0, $1]) }).filter { q.contains($0) }.count
    }

    mutating func admit(_ p: Plan, in snapshot: Snapshot) -> Bool {
        guard steps < 8, failures < 2, now() < deadline else { return false }
        let state = Self.signature(snapshot)
        let signature = state + "|" + p.words + "|" + String(describing: p.target?.rect)
        guard attempts.insert(signature).inserted else { return false }
        observed.insert(state)
        steps += 1
        previousTitle = snapshot.title
        lastTarget = p.target?.label ?? ""
        pending = p.words
        return true
    }

    mutating func record(before: Snapshot, after: Snapshot, echo: Echo) {
        let changed = Self.signature(before) != Self.signature(after)
        let progress = changed && !observed.contains(Self.signature(after))
        if !progress { failures += 1 }
        let result = progress ? (echo == .silent ? "仅观察到变化" : "界面变化") : changed ? "回到旧页面" : "无变化，换一条路径"
        history.append("\(pending.prefix(55)) → \(result)「\(after.title.prefix(50))」")
        pending = ""
    }
}
