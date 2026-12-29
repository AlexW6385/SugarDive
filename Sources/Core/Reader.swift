import Foundation

/// How a phrase refers to something, before looking at the screen.
public struct Want: Hashable, Sendable {
    public var name = "", kind: Kind?
    /// Positions said before the name pick one of several. Said after it, they can also mean a neighbor.
    public var before = [Side](), after = [Side]()
    /// Counted from 1, or -1 for the last one.
    public var nth: Int?
    public var this = false
    /// The menu it was said to be in.
    public var inside = ""
    var bare: Bool { name.isEmpty && kind == nil && before.isEmpty && after.isEmpty && nth == nil && !this }
}
public enum Ask: Hashable, Sendable {
    case point(Verb?, Want, times: Int)
    case type(String, field: String, submit: Bool)
    case search(String, field: String)
    case key(Chord, times: Int)
    case scroll(x: Int, y: Int, amount: Int, sides: [Side], times: Int)
    case drag(from: String, to: String)
}
/// Every way to read a phrase in which each word is either part of the name or explained by the grammar.
/// A word nobody can explain therefore stays in the name, and no name on screen will match it.
public enum Reader {
    public static func read(_ raw: String) -> [Ask] {
        let k = key(raw)
        guard !k.isEmpty else { return [] }
        var out = [Ask]()
        out += typing(raw) + search(raw)
        if let a = scroll(k) { out.append(a) }
        if let a = keys(k) { out.append(a) }
        out += drags(k)
        // 显示分享的操作 opens its context menu.
        for tail in ["的操作", "的选项", "的菜单", "的右键菜单"] where k.hasSuffix(tail) {
            for case .point(let v, let w, _) in points(String(k.dropLast(tail.count)))
            where !w.name.isEmpty && (v == .open || v == nil) {
                out.append(.point(.right, w, times: 1))
            }
        }
        out += inside(k)
        return out + points(k)
    }

    // MARK: Names with words around them

    struct Mods: Hashable {
        var verb: Verb?, sides = [Side](), nth: Int?, kind: Kind?, this = false, times: Int?
        func adding(_ tag: Tag) -> Mods? {
            var m = self
            switch tag {
            case .filler, .the: break
            case .polite: guard verb == nil else { return nil }
            case .this: m.this = true
            case .verb(let v):
                // The second 开 in 打开开发者工具 belongs to the name.
                guard v != verb, let both = Reader.join(verb, v) else { return nil }
                m.verb = both
            case .side(let s):
                guard sides.isEmpty || (sides.count == 1 && s.count == 1 && sides != s) else { return nil }
                m.sides += s
            case .nth(let n):
                guard nth == nil else { return nil }
                m.nth = n
            case .kind(let k):
                guard kind == nil else { return nil }
                m.kind = k
            case .times(let n):
                guard times == nil else { return nil }
                m.times = n
            }
            return m
        }
    }
    /// 点 adds nothing to a more specific verb, as in 右键点一下 or 点一下打开.
    static func join(_ a: Verb?, _ b: Verb?) -> Verb?? {
        guard let a else { return .some(b) }
        guard let b, a != b else { return .some(a) }
        if a == .press { return .some(b) }
        if b == .press { return .some(a) }
        // 双击打开项目
        if a == .double, b == .open { return .some(a) }
        return nil
    }
    private struct End: Hashable { var at: Int, mods: Mods }
    private static func boundary(_ q: [Character], _ i: Int) -> Bool {
        i <= 0 || i >= q.count || q[i].han || q[i - 1].han || q[i] == " " || q[i - 1] == " "
    }
    private static func ends(_ q: [Character], left: Bool) -> [End] {
        var seen: Set<End> = [End(at: left ? 0 : q.count, mods: Mods())]
        var open = Array(seen)
        func add(_ at: Int, _ m: Mods?) {
            guard let m, boundary(q, at) else { return }
            var at = at
            if left {
                while at < q.count, q[at] == " " { at += 1 }
            } else {
                while at > 0, q[at - 1] == " " { at -= 1 }
            }
            let e = End(at: at, mods: m)
            if seen.count < 400, seen.insert(e).inserted { open.append(e) }
        }
        while let e = open.popLast() {
            if left {
                guard e.at < q.count else { continue }
                for t in Words.left[q[e.at]] ?? []
                where e.at + t.text.count <= q.count && q[e.at..<e.at + t.text.count].elementsEqual(t.text) {
                    // In "right click" the first word is part of the verb.
                    if case .side = t.tag, q[(e.at + t.text.count)...].starts(with: " click") { continue }
                    add(e.at + t.text.count, e.mods.adding(t.tag))
                }
                for (tag, n) in counted(q[e.at...]) { add(e.at + n, e.mods.adding(tag)) }
            } else {
                guard e.at > 0 else { continue }
                for t in Words.right[q[e.at - 1]] ?? []
                where t.text.count <= e.at && q[e.at - t.text.count..<e.at].elementsEqual(t.text) {
                    add(e.at - t.text.count, e.mods.adding(t.tag))
                }
                for start in max(0, e.at - 14)..<e.at where boundary(q, start) {
                    for (tag, n) in counted(q[start..<e.at]) where start + n == e.at {
                        add(start, e.mods.adding(tag))
                    }
                }
            }
        }
        return Array(seen)
    }
    private static let ordinals = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10, "last": -1,
    ]
    /// 第三个, 倒数第二个, 最后一个, 三次 and their English forms at the start of the text.
    static func counted(_ q: ArraySlice<Character>) -> [(Tag, Int)] {
        let text = String(q)
        var out = [(Tag, Int)]()
        func classifier(_ rest: Substring) -> Substring {
            rest.first.map(Words.classifiers.contains) == true ? rest.dropFirst() : rest
        }
        func add(_ tag: Tag, _ rest: Substring) { out.append((tag, text.count - rest.count)) }
        for (lead, sign) in [("第", 1), ("倒数第", -1)] where text.hasPrefix(lead) {
            if let (n, rest) = numeral(text.dropFirst(lead.count)), n < 100 {
                add(.nth(sign * n), classifier(rest))
                if classifier(rest) != rest { add(.nth(sign * n), rest) }
            }
        }
        if text.hasPrefix("最后") {
            let rest = text.dropFirst(2)
            add(.nth(-1), rest)
            for middle in ["一", "那", "1"] where rest.hasPrefix(middle) {
                add(.nth(-1), classifier(rest.dropFirst()))
            }
        }
        for lead in ["头一", "首"] where text.hasPrefix(lead) {
            let rest = text.dropFirst(lead.count)
            if classifier(rest) != rest { add(.nth(1), classifier(rest)) }
        }
        if let (n, rest) = numeral(text[...]), (2...20).contains(n), let c = rest.first {
            // 点两下 is a double click, which has its own words.
            if "次遍".contains(c) || (c == "下" && n > 2) { add(.times(n), rest.dropFirst()) }
            if rest.hasPrefix(" times") { add(.times(n), rest.dropFirst(6)) }
        }
        let word = String(text.prefix { $0.isASCII && $0.isLetter })
        if let n = ordinals[word] { add(.nth(n), text.dropFirst(word.count)) }
        if text.hasPrefix("twice") { add(.times(2), text.dropFirst(5)) }
        return out
    }
    static func points(_ k: String) -> [Ask] {
        let q = Array(k)
        let rights = ends(q, left: false)
        var seen = Set<Ask>()
        for l in ends(q, left: true) {
            for r in rights where l.at <= r.at {
                if l.at == r.at, l.mods == Mods(), r.mods == Mods() { continue }
                guard let verb = join(l.mods.verb, r.mods.verb), l.mods.nth == nil || r.mods.nth == nil,
                    l.mods.kind == nil || r.mods.kind == nil, l.mods.times == nil || r.mods.times == nil
                else { continue }
                var w = Want()
                w.name = String(q[l.at..<r.at])
                w.kind = l.mods.kind ?? r.mods.kind
                w.before = l.mods.sides
                w.after = r.mods.sides
                w.nth = l.mods.nth ?? r.mods.nth
                w.this = l.mods.this || r.mods.this
                if w.name.isEmpty {
                    w.before += w.after
                    w.after = []
                }
                // 点两次 is a double click, which has its own words.
                let times = l.mods.times ?? r.mods.times ?? 1
                if times == 2, verb == .press { continue }
                // 移到分享上面 means onto it, not above it.
                if verb == .hover, w.after == [.up] { w.after = [] }
                guard Set(w.before).count == w.before.count, verb != nil || !w.bare else { continue }
                seen.insert(.point(verb, w, times: times))
            }
        }
        return Array(seen)
    }
    /// The words that remain once everything around the name is taken off.
    public static func core(_ phrase: String) -> String {
        points(key(phrase)).compactMap { a -> String? in
            if case .point(_, let w, _) = a, !w.name.isEmpty { return w.name }
            return nil
        }.min { ($0.count, $0) < ($1.count, $1) } ?? key(phrase)
    }
    private static func inside(_ k: String) -> [Ask] {
        var out = [Ask]()
        for mark in ["菜单里面的", "菜单里的", "菜单中的", "菜单下的", "菜单下面的", "菜单的", "菜单里", "菜单中", "里面的", "里的", "中的"] {
            guard let r = k.range(of: mark), r.lowerBound > k.startIndex, r.upperBound < k.endIndex else {
                continue
            }
            let menu = points(String(k[..<r.lowerBound])).filter {
                if case .point(_, let w, _) = $0 {
                    return !w.name.isEmpty && w.nth == nil && w.before.isEmpty
                }
                return false
            }
            for case .point(let v, let place, _) in menu {
                for case .point(let u, var w, let times) in points(String(k[r.upperBound...])) + [
                    .point(nil, named(String(k[r.upperBound...])), times: 1)
                ] {
                    guard let verb = join(v, u), !w.name.isEmpty else { continue }
                    w.inside = place.name
                    out.append(.point(verb, w, times: times))
                }
            }
        }
        return Array(Set(out))
    }
    private static func named(_ name: String) -> Want {
        var w = Want()
        w.name = name
        return w
    }

    // MARK: Text

    private static let typers = [
        "输入", "键入", "打字", "填写", "填入", "填上", "写上", "写下", "写入", "填", "写", "type in", "type", "enter", "input",
    ]
    private static let searchers = [
        "搜索一下", "搜索", "搜寻", "搜一下", "搜一搜", "搜", "查找一下", "查找", "查一下", "查询", "检索", "search for", "search",
        "look up",
    ]
    /// Only a verb so far, so the name is probably still to come.
    static func bare(_ phrase: String) -> Bool {
        let k = key(phrase)
        return typers.contains(k) || searchers.contains(k)
            || points(k).contains { a in
                if case .point(_?, let w, _) = a { return w.bare } else { return false }
            }
    }
    /// Text to type stays exactly as said, apart from one separator after the command word.
    static func typing(_ raw: String) -> [Ask] {
        for verb in typers {
            let asks = objects(raw, verb).compactMap { field, rest -> Ask? in
                // 输入搜索猫 asks for a search.
                if searchers.contains(where: { rest.lowercased().hasPrefix($0) && rest.count > $0.count }) {
                    return nil
                }
                // 写封信 and 写一句祝福 describe a text, they are not the text.
                if verb == "写", "一个封篇段句首几两".contains(rest.first!) { return nil }
                var text = rest
                if verb == "输入", let intro = text.range(of: #"^一下[，, ]*说[，, ]*[嗯呃额]*[，, ]*"#,
                    options: .regularExpression), intro.upperBound < text.endIndex {
                    text.removeSubrange(intro)
                }
                var submit = false
                if let r = text.range(
                    of:
                        "[\\s,，。]*(然后|接着|并且|再|并|and|then)+\\s*(按一下|按下|按|敲一下|敲|press|hit)?\\s*(回车键|回车|确认键|搜索|enter|return|search)[。.]?$",
                    options: [.regularExpression, .caseInsensitive]), r.lowerBound > text.startIndex
                {
                    text.removeSubrange(r)
                    submit = true
                }
                for (a, b) in [("“", "”"), ("\"", "\""), ("「", "」"), ("‘", "’")]
                where text.count > 2 && text.hasPrefix(a) && text.hasSuffix(b) {
                    text = String(text.dropFirst().dropLast())
                }
                let here = field == "这" && raw.contains("在这里输入")
                return .type(text, field: here ? "" : field, submit: submit)
            }
            if !asks.isEmpty { return asks }
        }
        return []
    }
    static func searchPrefix(_ text: String) -> Bool {
        let k = key(text)
        guard ["搜索", "搜索一下", "搜一下", "搜一搜", "搜"].contains(where: k.hasSuffix) else { return false }
        if ["搜索", "搜索一下", "搜一下", "搜一搜", "搜"].contains(k) { return true }
        return siteSearch(k + "词") != nil && search(text).isEmpty
    }

    /// A named destination before 搜索 describes the site, not an input whose label is the site name.
    static func siteSearch(_ text: String) -> (scope: String, query: String)? {
        guard case .search(let query, let field)? = search(text).first, !field.isEmpty,
            !["页面", "网页", "这里", "浏览器", "搜索", "地址", "输入", "框", "栏", "字段"].contains(where: field.contains),
            !Reply.negated(text) else { return nil }
        return (field, query)
    }

    /// Something to write or to look up, without a word about where.
    static func freeText(_ text: String) -> Bool {
        guard !Reply.negated(text) else { return false }
        return (typing(text) + search(text)).contains {
            switch $0 {
            case .type(_, let field, _), .search(_, let field): return field.isEmpty
            default: return false
            }
        }
    }

    static func stopTask(_ text: String) -> Bool {
        key(text).range(of: #"^(你|请|先|把|帮我|给我|现在|当前|之前|刚才|所有|全部|正在进行|的|这些|这个|任务|操作|都)*(停掉|停下来|停止|取消|中止)(所有|全部|当前|的|任务|操作|吧|一下|了)*$"#,
            options: .regularExpression) != nil && ["任务","操作"].contains(where: text.contains)
    }

    static func command(_ text: String) -> String {
        if text.range(of: #"^(uh|um|erm)([ ,]+)(do it again|one more time)$"#,
                      options: [.caseInsensitive, .regularExpression]) != nil {
            return "do it again"
        }
        let plain = text.replacingOccurrences(of: #"^([呃嗯额哎]+[，,、 ]*)+"#, with: "", options: .regularExpression)
        if let r = plain.range(of: #"^(不是.*?[，,]\s*)?只(?=搜|查找)"#, options: .regularExpression) {
            return String(plain[r.upperBound...])
        }
        return plain
    }

    static func checkedReply(_ reply: String) -> String {
        // Match an assertion or promise at the start of a clause, including after an acknowledgement.
        let action = "(?:打开|点击|关闭|发送|输入|删除|播放|启动|切换|搜索|点赞|完成|执行|新建|刷新|调高|调低|设置|操作|记录|返回|回到|按下|按键|显示桌面|切回)"
        let claim = #"(?:^|[，,；;：:])\s*(?:好的?|收到|明白了|我|刚刚|刚才|\s)*(?:已(?:经)?|成功|正在|现在|马上|这就|立即|将|为您|为你|帮你|帮您)(?:为您|为你|帮你|帮您|成功|将|把|该|这个|所选|\s)*"# + action
        let promise = #"(?:^|[，,])\s*(?:好的?|明白了|收到)[，, ]+"# + action + #"(?!框|栏|按钮)"#
        let english = #"(?:^|[,;])\s*(?:done\b|completed\b|(?:i(?:'ve| have)? )?(?:opened|clicked|executed|sent|closed|deleted|switched|pressed|returned|shown)\b|i(?:'ll| will) (?:open|click|execute|send|close|delete|switch|press|return|show)\b|(?:i am|i’m|i'm) (?:pressing|returning|switching|showing)\b)"#
        let clauses = reply.components(separatedBy: CharacterSet(charactersIn: "。！!.\n"))
        let asserted = clauses.contains { clause in
            guard !clause.contains("？"), !clause.contains("?") else { return false }
            return [claim, promise, english].contains {
                clause.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
            }
        }
        return asserted ? "No action taken. Please specify the target." : reply
    }

    static func aboutScreen(_ text: String) -> Bool {
        let q = key(text)
        return ["是不是","是否","页面","屏幕","界面","窗口","看到","看见","评论","列举","这些","显示","可见","列表","这页","这里","这条","这段"].contains(where: q.contains)
    }

    static func limitScreenClaim(_ text: String, reply: String) -> String {
        let q = key(text)
        guard aboutScreen(text) else { return reply }
        let exhaustive = ["只有","仅有","仅剩","一共","总共","全部","没有其他","没有更多","就是这些"]
        if exhaustive.contains(where: reply.contains) {
            let excerpts = reply.components(separatedBy: CharacterSet(charactersIn: "“”「」")).enumerated().compactMap { $0.offset % 2 == 1 ? $0.element : nil }
            return "I can’t confirm the total. Visible items include " + excerpts.joined(separator: "；")
        }
        if exhaustive.contains(where: q.contains) { return "The list may be incomplete. " + reply }
        return reply
    }

    static func question(_ text: String) -> Bool {
        let k = key(text)
        if Sum.said(text) != nil { return false }
        if ["是不是", "有没有", "是否", "能不能"].contains(where: k.contains),
           typing(text).isEmpty && search(text).isEmpty,
           ["你看看", "看看现在", "现在", "你看一下", "是不是", "是否", "当前"].contains(where: k.hasPrefix) {
            return true
        }
        if ["列举一下", "给我列出", "能读到", "看得见", "看不见吗","看得到吗","看到了吗","能看到吗","在哪儿","你看得到","你能看见"].contains(where: k.contains) { return true }
        if ["你为什么","你刚才点","你打开哪","你点了哪","你刚才做了什么"].contains(where: k.hasPrefix) { return true }
        if ["请问", "我想问", "回答我", "告诉我", "为什么", "怎么", "如何", "什么是", "你能看到",
            "你知道", "你会什么", "你能做什么", "你是谁", "现在几点", "what ", "why ", "how ", "where ", "who ", "which ", "do you ", "is there ", "are there ", "tell me "].contains(where: k.hasPrefix) { return true }
        guard typing(text).isEmpty, search(text).isEmpty,
            !["任务", "帮我", "点", "打开", "播放", "查一下", "找一下"].contains(where: k.hasPrefix) else { return false }
        return ["吗", "嘛", "是谁", "在哪", "在哪里", "几点了", "什么意思", "什么内容", "怎么样"].contains(where: k.hasSuffix)
            || ["是什么", "有什么", "有哪些", "多少", "怎么", "为什么", "哪一个", "哪个", "干什么"].contains(where: k.contains)
            || text.hasSuffix("？") || text.hasSuffix("?")
    }

    static func search(_ raw: String) -> [Ask] {
        for verb in searchers {
            let asks = objects(raw, verb).map { Ask.search($0.text, field: $0.field) }
            if !asks.isEmpty { return asks }
        }
        return []
    }
    /// Splits at a verb that takes free text. What stands before it may only be politeness or a place.
    private static func objects(_ raw: String, _ verb: String) -> [(field: String, text: String)] {
        var out = [(String, String)]()
        var from = raw.startIndex
        while let r = raw.range(of: verb, options: .caseInsensitive, range: from..<raw.endIndex) {
            from = r.upperBound
            // 搜索框 and 搜索栏 are things, not something to look for.
            if ["框", "栏", "索"].contains(where: raw[r.upperBound...].hasPrefix) { continue }
            if verb.first!.isASCII {
                if r.upperBound < raw.endIndex, raw[r.upperBound].word { continue }
                if r.lowerBound > raw.startIndex, raw[raw.index(before: r.lowerBound)].word { continue }
            }
            var before = key(String(raw[..<r.lowerBound]))
            var changed = true
            while changed {
                changed = false
                for w in Words.politeness.sorted(by: { $0.count > $1.count }) where before.hasPrefix(w) {
                    before = String(before.dropFirst(w.count)).trimmingCharacters(in: .whitespaces)
                    changed = true
                }
            }
            if !before.isEmpty {
                let lead = ["在", "往", "向", "给", "到", "把", "用"].first(where: before.hasPrefix)
                let tail = ["里面", "里边", "里", "中", "内", "上面", "上"].first(where: before.hasSuffix)
                guard lead != nil || tail != nil else { continue }
                before = String(before.dropFirst(lead?.count ?? 0).dropLast(tail?.count ?? 0))
                guard !before.isEmpty else { continue }
            }
            var text = raw[r.upperBound...]
            while let c = text.first, " ：:，,".contains(c) { text = text.dropFirst() }
            let rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { out.append((before, rest)) }
        }
        return out
    }

    // MARK: Whole phrases made of a small vocabulary

    /// Splits the whole text into known words, longest first. Nil when anything is left over.
    private static func scan<T>(_ k: String, _ words: [(String, T)]) -> [T]? {
        var dead = Set<String.Index>()
        func rest(_ at: String.Index) -> [T]? {
            if at == k.endIndex { return [] }
            if k[at] == " " { return rest(k.index(after: at)) }
            guard !dead.contains(at) else { return nil }
            for (w, t) in words.filter({ k[at...].hasPrefix($0.0) }).sorted(by: { $0.0.count > $1.0.count }) {
                let next = k.index(at, offsetBy: w.count)
                if w.last!.isASCII, next < k.endIndex, k[next].isASCII, k[next].word { continue }
                if let more = rest(next) { return [t] + more }
            }
            dead.insert(at)
            return nil
        }
        return rest(k.startIndex)
    }
    private enum Move {
        case motion, page, little, half, again, filler
        case toward(Int, Int)
        case bare(Int, Int)
        case edge(Int, Int)
        case area(Side)
    }
    private static let moves: [(String, Move)] = {
        var out = [(String, Move)]()
        for (c, x, y, side) in [
            ("上", 0, -1, Side.up), ("下", 0, 1, .down), ("左", -1, 0, .left), ("右", 1, 0, .right),
        ] {
            for lead in ["往", "向", "朝"] {
                for tail in ["", "面", "边"] { out.append((lead + c + tail, .toward(x, y))) }
            }
            out.append((c, .bare(x, y)))
            for tail in ["边", "侧", "面", "半边"] {
                for de in ["", "的"] { out.append((c + tail + de, .area(side))) }
            }
            for lead in ["最", "最靠"] {
                for tail in ["", "面", "边", "方", "侧"] { out.append((lead + c + tail, .edge(x, y))) }
            }
        }
        for (move, words) in [
            (Move.motion, "滚动|滚|滑动|滑|翻动|翻|拉动|拉|划动|划|刷|卷动|平移|轻扫|走|scroll|swipe"),
            (.edge(0, -1), "顶部|顶端|顶上|顶|最顶部|最顶上|最顶端|开头|最前面|最开始|top"),
            (.edge(0, 1), "底部|底端|底下|底|最底部|最底下|最底端|末尾|结尾|最后面|最后|bottom|end"),
            (.edge(-1, 0), "左侧边缘"), (.edge(1, 0), "右侧边缘"), (.page, "一页|一屏|页|屏|page"),
            (.half, "半页|半屏|一半|half a page|half page|half"),
            (.little, "一点点|一点儿|一点|一些|一小段|少许|几行|a little|a bit|slightly"),
            (.again, "继续|再|接着|again|keep"), (.toward(0, -1), "up"), (.toward(0, 1), "down"),
            (.toward(-1, 0), "left"), (.toward(1, 0), "right"),
            (.filler, "页面|网页|屏幕|窗口|列表|内容|区域|面板|栏|预览|这个|的|到|至|回|回到|返回|返回到|去|去到|跳到"),
            (.filler, "直接|一直|把|将|在|里|一下|动|吧|了|啊|帮我|请|给我|the|to|go|all|way"),
        ] { out += words.components(separatedBy: "|").map { ($0, move) } }
        return out
    }()
    static func scroll(_ k: String) -> Ask? {
        // Counts are taken out first, so 向下滚动三次 and 往下翻两页 need no words of their own.
        var text = k
        var times = 1
        var counted = false
        if let r = k.range(of: "[0-9二两三四五六七八九十]+ ?(次|下|页|屏|times|pages)", options: .regularExpression),
            let (n, rest) = numeral(k[r]), (2...20).contains(n)
        {
            times = n
            counted = !["次", "下", "times"].contains(rest.trimmingCharacters(in: .whitespaces))
            text.replaceSubrange(r, with: " ")
        }
        guard let list = scan(text, moves) else { return nil }
        var x = 0
        var y = 0
        var amount = 85
        var sides = [Side]()
        var moved = counted
        var edge = false
        for (i, m) in list.enumerated() {
            switch m {
            case .toward(let a, let b), .bare(let a, let b):
                guard x == 0, y == 0, !edge else { return nil }
                if case .bare = m {
                    // 下翻 and 下一页 move, a lone 下 does not.
                    guard i + 1 < list.count else { return nil }
                    switch list[i + 1] {
                    case .motion, .page: break
                    default: return nil
                    }
                } else {
                    moved = true
                }
                (x, y) = (a, b)
            case .motion, .page: moved = true
            case .half: amount = 50
            case .little: amount = 15
            case .edge(let a, let b):
                guard !edge else { return nil }
                (x, y, edge) = (a, b, true)
            case .area(let s): sides.append(s)
            case .again, .filler: break
            }
        }
        if edge {
            // 最下面 alone is a position, so it needs a verb that goes there.
            let goes = ["到", "回", "滚", "滑", "翻", "拉", "划", "去", "跳", "scroll", "go"].contains(
                where: k.contains)
            return goes ? .scroll(x: x, y: y, amount: 0, sides: sides, times: 1) : nil
        }
        if x == 0, y == 0 {
            guard k == "翻页" || k == "翻一页" || k == "scroll" || k == "滚动" else { return nil }
            y = 1
        }
        return moved ? .scroll(x: x, y: y, amount: amount, sides: sides, times: times) : nil
    }
    private enum Stroke {
        case lead, tail, filler
        case mod(Chord.Mods)
        case key(String)
        case letter(String)
    }
    private static let strokes: [(String, Stroke)] = {
        var out = [(String, Stroke)]()
        for w in ["按一下", "按下", "按", "敲一下", "敲下", "敲", "摁一下", "摁", "press", "hit", "push"] {
            out.append((w, .lead))
        }
        for (m, words) in [
            (Chord.Mods.command, "command cmd 命令键 苹果键"), (.shift, "shift 上档键"), (.option, "option alt 选项键"),
            (.control, "control ctrl 控制键"),
        ] { for w in words.split(separator: " ") { out.append((String(w), .mod(m))) } }
        for (k, words) in [
            ("return", "回车键|回车|确认键|换行键|换行|return|enter"), ("space", "空格键|空格|space bar|space"),
            ("tab", "制表键|制表|tab|下一栏|跳到下一栏|下一个输入框|下一个框"),
            ("escape", "退出键|取消键|escape|esc"), ("delete", "退格键|退格|删除键|backspace|delete"),
            ("forwarddelete", "向前删除键|向前删除|forward delete"),
            ("up", "上箭头|向上箭头|上方向键|方向键上|向上键|上键|光标上移|上移|上一个|上一项|选上一个|上一个结果|向上移动|up arrow"),
            ("down", "下箭头|向下箭头|下方向键|方向键下|向下键|下键|光标下移|下移|下一个|下一项|选下一个|下一个结果|向下移动|down arrow"),
            ("left", "左箭头|向左箭头|左方向键|方向键左|向左键|光标左移|左移|向左移动|left arrow"),
            ("right", "右箭头|向右箭头|右方向键|方向键右|向右键|光标右移|右移|向右移动|right arrow"),
            ("pageup", "上翻页键|page up"), ("pagedown", "下翻页键|page down"), ("home", "home"), ("end", "end"),
        ] { for w in words.components(separatedBy: "|") { out.append((w, .key(k))) } }
        for n in 1...12 { out.append(("f\(n)", .key("f\(n)"))) }
        for (k, words) in [
            ("=", "等号|等于号|equals"), ("-", "减号|连字符|minus"), (".", "句号|period"), (",", "逗号|comma"),
            ("/", "斜杠|slash"), (";", "分号"),
        ] {
            for w in words.components(separatedBy: "|") { out.append((w, .letter(k))) }
        }
        for c in "abcdefghijklmnopqrstuvwxyz0123456789" { out.append((String(c), .letter(String(c)))) }
        for w in ["加上", "加", "和", "键", "组合键", "快捷键", "key", "and"] {
            out.append((w, w == "键" || w == "key" ? .tail : .filler))
        }
        for w in ["一下", "吧", "帮我", "请", "再", "the"] { out.append((w, .filler)) }
        return out
    }()
    static func keys(_ k: String) -> Ask? {
        if ["上一栏", "跳到上一栏", "上一个输入框", "上一个框"].contains(k) { return .key(Chord("tab", .shift), times: 1) }
        var text = k
        var times = 1
        if let r = k.range(of: "[0-9二两三四五六七八九十]+ ?(次|下|times)", options: .regularExpression),
            let (n, _) = numeral(k[r]), (1...20).contains(n)
        {
            times = n
            text.replaceSubrange(r, with: " ")
        }
        guard let list = scan(text, strokes) else { return nil }
        var chord = Chord("")
        var asked = false
        var letter = false
        for s in list {
            switch s {
            case .lead, .tail: asked = true
            case .mod(let m): chord.mods.insert(m)
            case .key(let n):
                guard chord.key.isEmpty else { return nil }
                chord.key = n
            case .letter(let n):
                guard chord.key.isEmpty else { return nil }
                chord.key = n
                letter = true
            case .filler: break
            }
        }
        // A letter alone is a name or part of a sentence, not a key.
        guard !chord.key.isEmpty, !letter || asked || !chord.mods.isEmpty else { return nil }
        return .key(chord, times: times)
    }
    private static let drops = [
        "拖动到", "拖拽到", "拖放到", "拖移到", "拖到", "拖进", "拖入", "拖去", "移动到", "移动至", "移到", "移至", "移进", "移入", "放到",
        "放进", "放入", "放在", "挪到", "挪进", "丢到", "丢进", "扔到", "扔进",
    ]
    static func drags(_ k: String) -> [Ask] {
        var out = [Ask]()
        for verb in drops {
            guard let r = k.range(of: verb), r.upperBound < k.endIndex else { continue }
            let from = String(k[..<r.lowerBound])
            if ["鼠标", "指针", "光标"].contains(where: from.contains) { continue }
            // 移到分享 moves the pointer. Only 拖 implies something is being held.
            if points(from).isEmpty, from.isEmpty, !verb.hasPrefix("拖") { continue }
            out.append(.drag(from: from, to: String(k[r.upperBound...])))
        }
        for (lead, joints) in [
            ("拖动", ["到", "进", "至"]), ("拖拽", ["到", "进"]), ("拖", ["到", "进", "至"]), ("移动", ["到", "进", "至"]),
            ("drag", [" to ", " into ", " onto "]), ("move", [" to ", " into "]),
        ] {
            guard let v = k.range(of: lead) else { continue }
            for joint in joints {
                guard let r = k.range(of: joint, range: v.upperBound..<k.endIndex),
                    r.lowerBound > v.upperBound,
                    r.upperBound < k.endIndex
                else { continue }
                let from = String(k[v.upperBound..<r.lowerBound])
                if ["mouse", "pointer"].contains(where: from.contains) { continue }
                out.append(.drag(from: from, to: String(k[r.upperBound...])))
            }
        }
        return Array(Set(out))
    }
}
