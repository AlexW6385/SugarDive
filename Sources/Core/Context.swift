import Foundation

/// References are local to a window. A previous model answer is never evidence of a visible control.
struct TurnContext {
    private var pid: Int32 = 0, window = 0, title = "", expires = 0.0
    var lastSearch: String?
    var tabTopic = false
    func history(for snapshot: Snapshot) -> [String] {
        guard snapshot.pid == pid, snapshot.window == window, !snapshot.secret, now() <= expires else { return [] }
        var lines = Array(dialogue.suffix(2)) + actions.suffix(2).map { "已执行：" + $0 }
        if title == snapshot.title, let lastSearch { lines.append("最近搜索词：" + lastSearch) }
        return Array(lines.suffix(4))
    }
    private(set) var actions = [String]()
    mutating func performed(_ words: String) {
        actions = Array(actions.suffix(2)) + [String(words.prefix(100))]
    }
    private var anchor = "", firstNumber = "", scopedAction = ""
    private(set) var dialogue = [String]()

    mutating func observe(_ s: Snapshot) {
        if s.secret || s.pid != pid || s.window != window || now() > expires {
            self = TurnContext()
        }
        if title != s.title { lastSearch = nil; anchor = ""; scopedAction = "" }
        (pid, window, title, expires) = (s.pid, s.window, s.title, now() + 120)
    }

    mutating func remember(_ input: String, _ result: String) {
        dialogue = dialogue.suffix(3) + ["「\(input.prefix(66))」→ \(result.prefix(72))"]
    }

    static func contextual(_ text: String) -> Bool {
        ["刚才", "之前", "上一个", "第一", "原来", "不是", "不对", "这个", "那个", "刚刚", "重新", "上一", "它", "该条"]
            .contains(where: text.contains)
    }

    /// A command that names an object and an action needs a relationship, not two independent matches.
    mutating func related(_ text: String, _ s: Snapshot, question: Bool, trace: (String) -> Void) -> Outcome? {
        let q = key(text)
        let nouns = ["评论", "回复", "消息", "帖子", "条目", "卡片", "这行", "那行", "文件", "项目", "记录", "文章"]
        let actions = [("点赞", ["点赞","赞","like","upvote"]), ("收藏", ["收藏","favorite","save"]),
                       ("分享", ["分享","share"]), ("下载", ["下载","download"]), ("删除", ["删除","delete"]),
                       ("回复", ["回复","reply"]), ("编辑", ["编辑","edit"])]
        let verb = actions.first { q.replacingOccurrences(of: "点个赞", with: "点赞").contains($0.0) }
        let refers = Self.contextual(q) || q.contains("这条") || q.contains("那条")
        let retry = verb != nil && verb?.0 == scopedAction && q.count <= 5 && !q.contains("视频")
        let qualified = nouns.contains(where: q.contains) || refers || retry
        guard qualified, question || verb != nil else {
            if verb != nil { scopedAction = "" }
            return nil
        }
        if !question, let verb { scopedAction = verb.0 }
        let visible = s.elements.filter { !$0.hidden && !$0.secure && $0.place == .window && $0.path.isEmpty }
        let candidates = visible.filter { [.text,.row,.link,.other].contains($0.kind) && $0.label.count >= 3 }
        let scored = candidates.map { ($0, Goal.score(q, key($0.label))) }.filter { $0.1 >= 2 }
        let best = scored.map(\.1).max()
        let hits = scored.filter { $0.1 == best }.map(\.0)
        if hits.count == 1 { anchor = hits[0].label }
        else if !hits.isEmpty || !(refers || retry) { anchor = "" }
        guard !question, let verb, !Reply.negated(text) else { return nil }
        // Plain object names like 下载文件 are not references to a particular row.
        guard refers || retry || !hits.isEmpty || q.contains("评论") || q.contains("的" + verb.0) else { return nil }
        let refs = candidates.filter { !$0.label.isEmpty && $0.label == anchor }
        let buttons = visible.filter { e in
            guard e.enabled, e.active, [.button,.toggle,.link,.other].contains(e.kind) else { return false }
            return e.names.contains { name in
                let label = key(name)
                return verb.1.contains { label == $0 || (label.hasPrefix($0) && label.dropFirst($0.count).allSatisfy(\.isNumber)) }
            }
        }
        trace("relation anchors=\(refs.count) actions=\(buttons.count) unnamed=\(visible.filter { $0.active && $0.label.isEmpty }.count)")
        // 那个 and 不对 alone do not make it about a particular row.
        guard refs.count == 1 else {
            let owned = q.replacingOccurrences(of: "点个赞", with: "点赞").contains("的" + verb.0)
            return (owned || retry || nouns.contains(where: q.contains)) && Reply.correction(text) == nil ? .blocked("请读出目标里有辨识度的几个字") : nil
        }
        let ref = refs[0]
        let linked = buttons.filter { e in
            guard e.id != ref.id, e.parent > 0, ref.parent > 0 else { return false }
            func family(_ element: Element) -> Set<Int> {
                var ids = Set<Int>(), current = element
                for _ in 0..<3 {
                    guard let p = s.get(current.parent), p.id > 0,
                        !["AXWebArea","AXWindow","AXScrollArea","AXList","AXTable"].contains(p.role),
                        p.rect.height < s.bounds.height * 0.55 else { break }
                    ids.insert(p.id)
                    current = p
                }
                return ids
            }
            return !family(ref).isDisjoint(with: family(e))
        }
        guard linked.count == 1 else {
            return .blocked("看到了目标，但无法确定对应的「\(verb.0)」按钮，已停下")
        }
        if linked[0].state == "1", linked[0].kind == .toggle { return .say("它已经选中了") }
        return .act(Plan(Action(.press), linked[0]))
    }

    /// Arithmetic context depends on the controls, not the application name. Apply operators to the
    /// actual display, even when it has changed manually since the last request.
    static func numeric(_ s: Snapshot) -> Bool {
        let keys = Set(s.elements.filter { $0.active && $0.enabled && !$0.hidden }.map(\.label))
        return "0123456789".allSatisfy { keys.contains(String($0)) } &&
            !keys.isDisjoint(with: ["+", "−", "×", "÷", "=", "Multiply", "Add", "All Clear", "乘", "加", "清零"])
    }

    mutating func performed(_ p: Plan, on s: Snapshot) {
        guard Self.numeric(s) else { return }
        if p.action.op == .press, let label = p.target?.label, ["AC","All Clear","清零"].contains(label) { firstNumber = "" }
        guard p.action.op == .type, let body = p.action.text else { return }
        let value = body.prefix { $0.isNumber || $0 == "." }
        if !value.isEmpty, firstNumber.isEmpty { firstNumber = String(value) }
    }

    func arithmetic(_ text: String, _ s: Snapshot) -> Outcome? {
        guard Self.numeric(s) else { return nil }
        let q = key(text)
        var body = text.replacingOccurrences(of: #"[，,。！\s]"#, with: "", options: .regularExpression)
        if ["第一个","一开始","最初","原来"].contains(where: q.contains),
           ["数字","数值","那个数","输入","恢复"].contains(where: q.contains) {
            guard !firstNumber.isEmpty else { return .blocked("没有可靠的初始数值") }
            var plan = Plan(Action(.type, text: firstNumber, harmless: true))
            plan.resetNumber = true
            return .act(plan)
        }
        body = body.replacingOccurrences(of: #"^(请|帮我|再|接着|然后|继续|把它|用结果|等于|算一下|计算|输入|输一下)+"#, with: "", options: .regularExpression)
        body = body.replacingOccurrences(of: #"(输一下|等于多少|是多少|等于|吧|一下)$"#, with: "", options: .regularExpression)
        body = Transcript.digits(body)
        for (name, symbol) in [("乘以","*"),("除以","/"),("加上","+"),("减去","-"),("乘","*"),("加","+"),("减","-"),("除","/"),("×","*"),("÷","/"),("−","-")] {
            body = body.replacingOccurrences(of: name, with: symbol)
        }
        if let n = body.firstIndex(where: \.isNumber), n > body.startIndex,
           Sound.of(String(body[..<n])) == Sound.of("乘以") { body = "*" + String(body[n...]) }
        if let op = body.first, "+-*/".contains(op) {
            guard let operand = Decimal(string: String(body.dropFirst())),
                body.dropFirst().allSatisfy({ $0.isNumber || $0 == "." }),
                Sum.of("1" + body) != nil, op != "/" || operand != 0 else { return .blocked("请说完整的运算和数字") }
            return .act(Plan(Action(.type, text: body, submit: true, harmless: true)))
        }
        if body.first?.isNumber == true, let op = body.last, "+-*/".contains(op) {
            return .blocked("还缺一个数，请说完整算式")
        }
        if body.first?.isNumber == true, body.allSatisfy({ $0.isNumber || $0 == "." }), Sum.of(body) != nil {
            return .act(Plan(Action(.type, text: body, harmless: true)))
        }
        return nil
    }
}
