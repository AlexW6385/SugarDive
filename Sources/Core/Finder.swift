import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// Elements that can be found by name, in either language.
public struct Index: Sendable {
    public let elements: [Element]
    let keys: [[String]]
    private let exact: [String: [Int]], alias: [String: [Int]]
    public init(_ elements: [Element], _ names: Names = Names()) {
        self.elements = elements
        var keys = [[String]]()
        var exact = [String: [Int]]()
        var alias = [String: [Int]]()
        for (i, e) in elements.enumerated() {
            let own = e.names.map(key).filter { !$0.isEmpty }
            keys.append(own)
            for k in Set(own) { exact[k, default: []].append(i) }
            var others = Set(e.names.flatMap(names.others).map(key))
            if e.role == "app" {
                // People leave out the maker: chrome for Google Chrome.
                for k in own {
                    let parts = k.split(separator: " ")
                    for n in 1..<max(1, parts.count) {
                        others.insert(parts.dropFirst(n).joined(separator: " "))
                    }
                    // vs code and vscode for Visual Studio Code.
                    if parts.count > 2, k.allSatisfy(\.isASCII) {
                        let short = String(parts.dropLast().compactMap(\.first))
                        others.formUnion([short + parts.last!, short + " " + parts.last!])
                    }
                }
            }
            for k in others.subtracting(own) where !k.isEmpty { alias[k, default: []].append(i) }
        }
        self.keys = keys
        self.exact = exact
        self.alias = alias
    }
    func named(_ name: String) -> [Element] { (exact[name] ?? []).map { elements[$0] } }
    func translated(_ name: String) -> [Element] { (alias[name] ?? []).map { elements[$0] } }
    /// The right sounds in the wrong characters, or nearly.
    func sounding(_ name: String) -> (Double, [Element])? {
        guard name.contains(where: \.han) else { return nil }
        let length = Double(Sound.of(name).count)
        var best = 0.2
        var found = [Element]()
        func test(_ k: String, _ list: [Element]) {
            guard k != name, abs(k.count - name.count) < 2, k.contains(where: \.han) else { return }
            let d = Sound.distance(name, k) / length
            guard d <= best, d == 0 || length > 1 else { return }
            if d < best { found = [] }
            best = d
            for e in list where !found.contains(where: { $0.id == e.id }) { found.append(e) }
        }
        for (i, own) in keys.enumerated() { for k in own { test(k, [elements[i]]) } }
        for (k, list) in alias { test(k, list.map { elements[$0] }) }
        return found.isEmpty ? nil : (best, found)
    }
    /// Every Chinese name in here, for comparing by sound.
    var spoken: [String] {
        Set(keys.joined()).union(alias.keys).filter {
            (1...12).contains($0.count) && $0.contains { $0.han || $0.isNumber }
        }.sorted()
    }
    /// Longer names that contain the words, or names that are a character or two off.
    func resembling(_ name: String) -> [Element] {
        let han = name.contains(where: \.han)
        guard name.count >= (han ? 2 : 3) else { return [] }
        let chars = Array(name)
        var scored = [(Double, Element)]()
        func score(_ k: String) -> Double? {
            guard k.count <= 40 else { return nil }
            if let r = k.range(of: name) {
                let before = r.lowerBound > k.startIndex ? k[k.index(before: r.lowerBound)] : " "
                let after = r.upperBound < k.endIndex ? k[r.upperBound] : " "
                let whole = han || (!(before.word && !before.han) && !(after.word && !after.han))
                if whole { return 1 + Double(name.count) / Double(k.count) }
            }
            // Shared characters in the same order: 加入购物车 and 添加到购物车 have four of them.
            guard chars.count >= 3, k.count >= 3 else { return nil }
            let same = Double(2 * common(chars, Array(k))) / Double(chars.count + k.count)
            return same >= 0.7 ? same : nil
        }
        for (i, own) in keys.enumerated() {
            if let s = own.compactMap(score).max() { scored.append((s, elements[i])) }
        }
        for (k, list) in alias {
            if let s = score(k) { for i in list { scored.append((s * 0.99, elements[i])) } }
        }
        guard let top = scored.map(\.0).max() else { return [] }
        var seen = Set<Int>()
        // A clearly better match wins alone. Otherwise the person picks.
        return scored.filter { $0.0 >= top * 0.9 }.map(\.1).filter { seen.insert($0.id).inserted }
    }
}

public struct World: Sendable {
    public var snapshot: Snapshot, menu: Index, apps: Index, names: Names
    /// The app in front, the one used before it, and whatever is under the mouse pointer.
    public var front: Element?, previous: Element?, pointer: Element?
    public init(
        _ snapshot: Snapshot, menu: Index = Index([]), apps: Index = Index([]), names: Names = Names(),
        front: Element? = nil,
        previous: Element? = nil, pointer: Element? = nil
    ) {
        self.snapshot = snapshot
        self.menu = menu
        self.apps = apps
        self.names = names
        self.front = front
        self.previous = previous
        self.pointer = pointer
    }
    public func get(_ id: Int?) -> Element? {
        snapshot.get(id) ?? menu.elements.first { $0.id == id } ?? apps.elements.first { $0.id == id }
    }
}

/// Words that name nothing on this screen.
public struct Miss: Sendable {
    public let phrase: String, name: String, verb: Bool
    /// It has a verb, or is short enough to be a name.
    public var request: Bool { verb || phrase.count <= 6 }
}
public enum Outcome: Sendable {
    case act(Plan)
    /// An answer in words. Nothing is done.
    case say(String)
    /// Several targets fit equally well. The person picks, nobody guesses.
    case choose([Plan])
    /// Understood, but it cannot be done now. Says why.
    case blocked(String)
    case unknown(Miss)

    var missed: Bool { if case .unknown = self { return true } else { return false } }
    /// The same, but the person has to agree first.
    var doubted: Outcome {
        func doubt(_ p: Plan) -> Plan { Plan(p.action, p.target, to: p.to, sure: false) }
        switch self {
        case .act(let p): return .act(doubt(p))
        case .choose(let list): return .choose(list.map(doubt))
        default: return self
        }
    }
}

/// Matches the readings of a phrase with what is on screen, in the menus and among the apps.
public struct Finder: Sendable {
    let world: World, last: Element?
    private let screen: Index
    public init(_ world: World, last: Element? = nil) {
        self.world = world
        self.last = last
        screen = Index(world.snapshot.elements.filter { $0.place == .window && $0.path.isEmpty }, world.names)
    }
    private enum Result {
        case plans([Plan])
        case blocked(String)
        /// Nothing is left to do.
        case done(String)
    }
    /// Lower is better. From 10 on the match is a guess that the person has to confirm.
    private typealias Found = (cost: Int, result: Result)
    private static let guess = 10

    public func resolve(_ phrase: String) -> Outcome { answer(phrase).0 }
    /// Whoever reads out a piece of a title, or says which tab, means just that one.
    private func quoted(_ phrase: String, closing: Bool = false) -> Element? {
        let k = key(phrase)
        guard
            closing || Finder.going.contains(where: k.contains) && !Finder.doing.contains(where: k.contains),
            Reader.typing(phrase).isEmpty, Reader.search(phrase).isEmpty
        else { return nil }
        let tab = k.contains("标签") || k.contains("选项卡")
        guard tab || !closing else { return nil }
        var pieces = [k]
        for w in Finder.around { pieces = pieces.flatMap { $0.components(separatedBy: w) } }
        let words = pieces.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 1 }
        let list = world.snapshot.elements.filter {
            $0.place == .window && $0.path.isEmpty && $0.enabled && !$0.label.isEmpty
                && (tab ? $0.kind == .tab : [.link, .button, .row, .text, .tab].contains($0.kind))
        }.map { e in (words.map { Finder.shared($0, key(e.label)) }.max() ?? 0, e) }
        guard let most = list.map(\.0).max(), most >= (tab ? 2 : 5) else { return nil }
        let found = list.filter { $0.0 == most }.map { holder($0.1) }
        let first = found.first { $0.active } ?? found[0]
        return found.allSatisfy { $0.label.hasPrefix(first.label) || first.label.hasPrefix($0.label) }
            ? first : nil
    }
    /// The longest piece that both have. Two letters weigh as much as one character.
    private static func shared(_ a: String, _ b: String) -> Double {
        let name = Array(b)
        var best = 0.0
        var row = [Double](repeating: 0, count: name.count + 1)
        for c in a {
            var last = 0.0
            for j in name.indices {
                let here = row[j + 1]
                row[j + 1] = c == name[j] ? last + (c.isASCII ? 0.5 : 1) : 0
                best = max(best, row[j + 1])
                last = here
            }
        }
        return best
    }
    /// The way to a tab that is to be closed and is not in front. Without it the wrong one would go.
    func behind(_ phrase: String) -> Plan? {
        guard key(phrase).contains("关"), let e = quoted(phrase, closing: true),
            !["1", "selected"].contains(e.state)
        else { return nil }
        return Plan(Action(.press), e)
    }
    private static let going = ["打开", "点", "看", "放", "回到", "切", "进", "去"]
    private static let doing = ["关", "删", "复制", "拖", "分享", "收藏", "下载", "右键", "双击"]
    private static let around = [
        "回到", "切换到", "切到", "打开", "点一下", "点开", "看一下", "看看", "播放", "那个", "这个", "刚才", "标签页", "标签", "选项卡", "视频",
        "文章", "链接",
        "一下", "给我", "帮我", "我想", "讲",
    ]
    /// 鼠标往右移一点.
    private func nudge(_ phrase: String) -> Plan? {
        let ways: [(String, Double, Double)] = [("左", -1, 0), ("右", 1, 0), ("上", 0, -1), ("下", 0, 1)]
        let shape = "^(把|让)?(鼠标|指针)(指针)?(再)?(往|向|朝)?([左右上下])(边|面)?(移动|移|挪|走|动)(一?点儿?|一下|一些)?$"
        let k = key(phrase)
        guard k.range(of: shape, options: .regularExpression) != nil, let p = world.pointer,
            let (name, x, y) = ways.first(where: { k.contains($0.0) })
        else { return nil }
        let far = k.contains("点") ? 80.0 : 200
        return Plan(
            Action(.hover), Element(p.id, p.role, [name + "边一点"], p.rect.offsetBy(dx: x * far, dy: y * far)))
    }
    /// The outcome and the reading that led to it, which a follow-up can build on. Without `guesses` this
    /// only looks for names that are exactly right, which is much faster.
    func answer(_ phrase: String, guesses: Bool = true) -> (Outcome, Ask?) {
        if let sum = Sum.said(phrase).flatMap(calculate) { return (sum, nil) }
        if let nudge = nudge(phrase) { return (.act(nudge), nil) }
        // The last page where there is one, and otherwise the last app.
        if key(phrase) == "回去", let back = Command.named["返回"]?.first,
            case .plans(let p)? = command(back)?.result
        {
            return (.act(p[0]), nil)
        }
        let commands = Command.named[Finder.stripped(phrase)] ?? Command.named[key(phrase)] ?? []
        let asks = Reader.read(phrase).filter { a in
            // 查找下一个 is a command as a whole and not a search for 下一个.
            if case .search = a { return commands.isEmpty } else { return true }
        }
        // The phrase as a whole comes before any reading that leaves some of its words out.
        var found = commands.compactMap { command($0) }.map { ($0.cost - 1, $0.result) }
        var source: (Int, Ask)?
        // Looser matching costs more time and is rarely needed.
        for loose in guesses ? [false, true] : [false] {
            for a in asks {
                let more = evaluate(a, loose: loose)
                if let cost = more.map(\.cost).min(), cost < source?.0 ?? 1000 { source = (cost, a) }
                found += more
            }
            if !loose, found.isEmpty {
                // 新建一个文件夹 is the item 新建文件夹.
                let short = Finder.stripped(phrase, little: false)
                for a in short == key(phrase) ? [] : Reader.read(short) {
                    let more = evaluate(a, loose: false)
                    if let cost = more.map(\.cost).min(), cost < source?.0 ?? 1000 { source = (cost, a) }
                    found += more
                }
            }
            if !found.isEmpty { break }
        }
        if found.isEmpty, let e = quoted(phrase), case .plans(let p) = plan(.open, e, 1) {
            return (.act(p[0]), nil)
        }
        return (outcome(found) ?? .unknown(miss(phrase, asks)), source?.1)
    }
    private func outcome(_ found: [Found]) -> Outcome? {
        guard let best = found.map(\.cost).min() else { return nil }
        var plans = [Plan]()
        var reason: String?
        for f in found where f.cost == best {
            switch f.result {
            case .plans(let list): for p in list where !plans.contains(p) { plans.append(p) }
            case .blocked(let why): reason = why
            case .done(let why): return .say(why)
            }
        }
        if best >= Finder.guess { plans = plans.map { Plan($0.action, $0.target, to: $0.to, sure: false) } }
        if plans.isEmpty { return .blocked(reason ?? "") }
        return plans.count == 1 ? .act(plans[0]) : .choose(plans)
    }
    private static let other = Set(["另一个", "另外一个", "另外那个", "换一个", "换那个", "其他的", "other one", "the other one"])
    /// Only a position or a count, without saying of what.
    static func elliptic(_ phrase: String) -> Bool {
        other.contains(key(phrase))
            || Reader.points(key(phrase)).contains { a in
                guard case .point(let v, let w, _) = a else { return false }
                return w.name.isEmpty && w.kind == nil && !w.this && (v == nil || v == .press)
                    && (!w.before.isEmpty || w.nth != nil)
            }
    }
    /// 左边的, 第二个, 另一个 or a new name after an earlier request, keeping its verb. The reading is nil
    /// when the words do not continue anything.
    func follow(_ phrase: String, _ before: Ask?, guesses: Bool = true) -> (Outcome, Ask?) {
        guard case .point(let verb, let old, let times)? = before, !old.name.isEmpty || old.kind != nil else {
            let (o, a) = answer(phrase, guesses: guesses)
            if case .unknown = o { return (o, nil) }
            return (o, a)
        }
        if Finder.other.contains(key(phrase)) {
            var w = old
            (w.before, w.after, w.nth) = ([], [], nil)
            var rest = [Found]()
            for f in point(verb, w, times, loose: false) {
                if case .plans(let list) = f.result {
                    rest.append((f.cost, .plans(list.filter { $0.target != last })))
                }
            }
            return (
                outcome(
                    rest.filter {
                        if case .plans(let l) = $0.result { return !l.isEmpty } else { return false }
                    }) ?? .blocked("没有别的了"), .point(verb, w, times: times)
            )
        }
        for a in Reader.points(key(phrase)) {
            guard case .point(let v, let new, _) = a, new.name.isEmpty, !new.this, v == nil || v == .press,
                !new.before.isEmpty || new.nth != nil
            else { continue }
            var w = old
            w.before = new.before
            w.after = []
            w.nth = new.nth
            w.kind = new.kind ?? old.kind
            if let o = outcome(point(verb, w, times, loose: false)) {
                return (o, .point(verb, w, times: times))
            }
        }
        let (o, a) = answer(phrase, guesses: guesses)
        if case .unknown = o { return (o, nil) }
        return (o, a)
    }
    /// Whether the phrase names something here without any guessing.
    public func fits(_ text: String) -> Bool {
        if Reply.of(text) != .request || !Reader.typing(text).isEmpty { return true }
        switch answer(text, guesses: false).0 {
        case .act(let p): return p.sure
        case .choose(let list): return list.allSatisfy(\.sure)
        default: return false
        }
    }
    /// The first transcript that means something on this screen, or a phrase that sounds just like it.
    public func sensible(_ versions: [String], follow: Bool = false, fits test: ((String) -> Bool)? = nil)
        -> String
    {
        let fits = test ?? fits
        // 去 alone would be a click where the pointer is. As another version of 回去 it only lost a word.
        func good(_ v: String) -> Bool { (v == versions[0] || !Reader.bare(v)) && fits(v) }
        if let v = versions.first(where: good) { return v }
        if let v = versions.lazy.flatMap(Ear.openings).first(where: good) { return v }
        let short = Reply.spoken + (follow ? Words.pointers : [])
        if let m = ear(short).closest(versions), m.sure, good(m.phrase) { return m.phrase }
        return versions[0]
    }
    /// The phrase that comes closest in sound, if one is close enough to ask about.
    public func sounding(_ versions: [String], follow: Bool = false) -> String? {
        guard let m = ear(follow ? Words.pointers : []).closest(versions), m.distance <= Ear.near else {
            return nil
        }
        return m.phrase
    }
    private func ear(_ short: [String]) -> Ear {
        Ear(names: screen.spoken, menus: world.menu.spoken, apps: world.apps.spoken, short: short)
    }
    /// Which of the offered plans the words mean, by position or by name.
    func pick(_ phrase: String, from plans: [Plan]) -> Plan? {
        let ends = plans.compactMap { $0.to ?? $0.target }
        guard ends.count == plans.count else { return nil }
        for a in Reader.points(key(phrase)) {
            guard case .point(let v, let w, _) = a, v == nil || v == .press, !w.this else { continue }
            let list = w.name.isEmpty ? ends : ends.filter { $0.names.map(key).contains(w.name) }
            guard !list.isEmpty, !w.before.isEmpty || !w.after.isEmpty || w.nth != nil || !w.name.isEmpty
            else { continue }
            var place = w
            place.before += place.after
            place.after = []
            if case .one(let e) = narrow(list, place), let i = ends.firstIndex(of: e) { return plans[i] }
        }
        return nil
    }
    func presses(_ list: [Element]) -> [Plan] {
        list.compactMap { e in if case .plans(let p) = plan(.press, e, 1) { return p[0] } else { return nil }
        }
    }
    /// The open apps, when somebody wants to switch to one whose name was not understood. They are few enough to
    /// choose by number. One that comes much closer than the others, as Chrome does to from, is the one. If not,
    /// 切回去 undoes it.
    func others(for versions: [String]) -> [Plan]? {
        let said = versions.filter { v in
            ["切", "换到", "跳到", "转到", "switch to"].contains(where: key(v).contains)
        }.flatMap(Reader.points).compactMap { a -> String? in
            guard case .point(.launch, let w, _) = a, w.kind == nil || w.kind == .app else { return nil }
            return w.name.isEmpty ? nil : w.name
        }
        let open = world.apps.elements.filter { $0.state == "running" && $0.id != world.front?.id }
        guard !said.isEmpty, !open.isEmpty else { return nil }
        /// Letters with letters and syllables with syllables.
        func like(_ a: String, _ b: String) -> Double {
            let han = a.contains(where: \.han)
            guard han == b.contains(where: \.han) else { return 0 }
            return han
                ? 1 - Sound.distance(a, b) / Double(max(Sound.of(a).count, Sound.of(b).count))
                : Double(2 * common(Array(a), Array(b))) / Double(a.count + b.count)
        }
        let ranked = open.map { app -> (app: Element, like: Double) in
            let words = app.names.flatMap { [key($0)] + key($0).split(separator: " ").map(String.init) }
            return (app, said.flatMap { s in words.map { like(s, $0) } }.max() ?? 0)
        }.sorted { $0.like > $1.like }
        let second = ranked.count > 1 ? ranked[1].like : 0
        if ranked[0].like >= 0.6, ranked[0].like - second >= 0.15 {
            return [Plan(Action(.open), ranked[0].app)]
        }
        return open.prefix(9).map { Plan(Action(.open), $0, sure: open.count > 1) }
    }
    /// The phrase without words that never change which command it is.
    static func stripped(_ phrase: String, little: Bool = true) -> String {
        var k = key(phrase)
        for w in (little ? ["一点儿?$"] : []) + [
            "帮我", "麻烦", "请", "给我", "一下", "到?(此处|这里|这儿)$", "(这个|那个|该|此|所选的?|选中的|当前的?)(内容|操作|东西|文字)?",
            "(?<![上下前后])一个", "把", "将", "现在", "吧", "^再", "the ", "this ", "please",
        ] {
            k = k.replacingOccurrences(of: w, with: "", options: .regularExpression)
        }
        return key(k)
    }
    private func evaluate(_ ask: Ask, loose: Bool) -> [Found] {
        switch ask {
        case .point(let verb, let want, let times): return point(verb, want, times, loose: loose)
        case .type(let text, let field, let submit): return type(text, field, submit, loose: loose)
        case .search(let text, let field):
            return field.isEmpty || ["网页", "网页中", "页面", "这里", "浏览器"].contains(field)
                ? search(text) : type(text, field, true, loose: loose)
        case .key(let chord, let times):
            return [(4, .plans([Plan(Action(.key, chord: chord, times: times))]))]
        case .scroll(let x, let y, let percent, let sides, let times):
            return scroll(Scroll(x, y, percent), sides, times)
        case .drag(let from, let to): return drag(from, to, loose: loose)
        }
    }

    // MARK: Things with a name or a position

    private func point(_ verb: Verb?, _ w: Want, _ times: Int, loose: Bool) -> [Found] {
        var out = [Found]()
        let plain = w.before.isEmpty && w.after.isEmpty && w.nth == nil && w.inside.isEmpty
        // 复制这段文字 is a command on the selection, 新建文件夹 is not the command 新建.
        if plain, !loose, [nil, .press, .open, .launch, .close].contains(verb),
            w.kind == nil || w.kind == .text || (w.this && w.kind == .row)
        {
            for c in Command.named[w.name] ?? [] { out += command(c, times).map { [$0] } ?? [] }
        }
        if plain, w.name.isEmpty || w.name == "窗口", !loose, let c = about(verb, w), let f = command(c) {
            out.append(f)
        }
        // Without a name 关闭标签页 is the command, also when there is only one tab.
        if plain, verb == .close || verb == .open, w.kind == .tab, w.name.isEmpty, !out.isEmpty { return out }
        if !w.inside.isEmpty { return out + inMenu(verb, w, times, loose: loose) }
        if w.bare, !loose, let verb, let e = world.pointer, [.press, .double, .right].contains(verb) {
            // 双击 on its own happens where the pointer is.
            return out + [(5, plan(verb, e, times))]
        }
        // 点击按钮 is clear enough, but there are many. Better to say so than to look for something that sounds
        // like 按钮.
        if plain, !loose, w.name.isEmpty, let kind = w.kind, kind != .app, !w.this,
            ![.close, .quit, .hide].contains(verb), unnamed(w) == nil
        {
            let some = world.snapshot.elements.contains { $0.path.isEmpty && kind.covers($0.kind, $0) }
            out.append((9, .blocked(some ? "这里不止一个，说名字或位置，例如「右边的收藏」" : "这里没有看到这样的")))
        }
        for (cost, list) in locate(verb, w, loose: loose) {
            let bucket = w.name.isEmpty ? list : collapse(list)
            switch narrow(bucket, w) {
            case .plans: break
            case .one(let e): out.append((cost, plan(verb, e, times)))
            case .many(let some):
                let results = some.map { plan(verb, $0, times) }
                let plans = results.flatMap { r -> [Plan] in
                    if case .plans(let p) = r { return p } else { return [] }
                }
                // 底部按钮 may be a name that is not on screen yet, so a mere position stays open.
                out.append(
                    (
                        cost + (w.name.isEmpty ? Finder.guess : 0),
                        plans.isEmpty ? results[0] : .plans(Array(plans.prefix(30)))
                    ))
            }
        }
        return out
    }
    /// 关闭, 退出 and 隐藏 without a name are about the window, tab or app in front.
    private func about(_ verb: Verb?, _ w: Want) -> Command? {
        let name: String
        switch (verb, w.kind) {
        case (.close, .tab?): name = "关闭标签页"
        case (.open, .tab?) where w.name.isEmpty && !w.this: name = "新建标签页"
        case (.open, nil) where w.name == "窗口": name = "新建窗口"
        case (.close, nil) where w.name == "窗口": name = "关闭窗口"
        case (.close, nil) where w.name.isEmpty: name = "关闭标签页"
        case (.quit, nil) where w.name.isEmpty, (.quit, .app?), (.close, .app?): name = "退出应用"
        case (.hide, nil) where w.name.isEmpty || w.name == "窗口", (.hide, .app?): name = "隐藏应用"
        case (.open, nil) where w.name.isEmpty && !w.this: name = "打开文件"
        default: return nil
        }
        return Command.named[name]?.first
    }
    private func locate(_ verb: Verb?, _ w: Want, loose: Bool) -> [(Int, [Element])] {
        if w.name.isEmpty {
            // A position alone is weak: 回到顶部 scrolls, it does not press the topmost button.
            return loose
                ? []
                : unnamed(w).map { [(w.kind == nil && w.nth == nil && !w.this ? Finder.guess + 2 : 0, $0)] }
                    ?? []
        }
        // A verb is only a name when something is really called like that. 点击 sounds much like 编辑.
        if loose, Reader.bare(w.name) { return [] }
        var out = [(Int, [Element])]()
        func add(_ base: Int, _ list: [Element]) {
            var groups = [Int: [Element]]()
            for named in list {
                guard var cost = price(verb, named, w, loose) else { continue }
                let e = holder(named)
                if let kind = w.kind, !kind.covers(e.kind, e) { cost += 4 }
                if groups[base + cost]?.contains(where: { $0.id == e.id && $0.place == e.place }) == true {
                    continue
                }
                groups[base + cost, default: []].append(e)
            }
            out += groups.map { ($0.key, $0.value) }
        }
        let away = world.snapshot.hidden.isEmpty ? [] : [Index(world.snapshot.hidden, world.names)]
        for index in [screen] + away + [world.menu, world.apps] {
            if loose {
                if let (d, list) = index.sounding(w.name) { add(Finder.guess + Int(d * 40), list) }
                add(Finder.guess * 2, index.resembling(w.name))
            } else {
                add(0, index.named(w.name))
                add(1, index.translated(w.name))
            }
        }
        return out
    }
    /// The link or button that a piece of text belongs to.
    private func holder(_ e: Element) -> Element {
        guard !e.active, e.place == .window else { return e }
        var next = world.snapshot.get(e.parent)
        for _ in 0..<4 {
            guard let p = next else { return e }
            if p.active { return [.link, .button].contains(p.kind) && p.rect.contains(e.center) ? p : e }
            next = world.snapshot.get(p.parent)
        }
        return e
    }
    /// How natural it is to use this verb on this element. Nil when it makes no sense.
    private func price(_ verb: Verb?, _ e: Element, _ w: Want, _ loose: Bool) -> Int? {
        // Menus and apps have no left or right and no second one.
        if e.place != .window, !w.before.isEmpty || !w.after.isEmpty || w.nth != nil { return nil }
        switch e.place {
        case .window:
            if verb == .quit || verb == .hide { return e.active ? 6 : nil }
            if verb == .close, e.kind != .toggle { return 6 }
            return (e.active ? 0 : 2) + (verb == .launch ? 3 : 0) + (e.hidden ? 3 : 0)
        case .menu:
            guard [nil, .press, .open].contains(verb) else { return nil }
            if w.kind == .menu, e.role == "AXMenuBarItem" { return 0 }
            // 底部按钮 asks for a button, so a menu item called 底部 is only a guess.
            return w.kind == nil || w.kind == .menu || w.this ? 5 : 10
        case .app:
            switch verb {
            case .launch, .quit, .hide: return 0
            case .close: return 1
            case .open: return w.kind == .app ? 0 : 1
            // A guess at an app needs a word like 打开, otherwise too much sounds like one.
            case nil: return loose ? nil : 7
            case .press: return loose ? nil : 9
            default: return nil
            }
        }
    }
    /// The window's own buttons are called by their commands, not counted among its contents.
    private static let frame = Set([
        "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
    ])
    private func unnamed(_ w: Want) -> [Element]? {
        let all = world.snapshot.elements.filter {
            $0.place == .window && $0.path.isEmpty && !Finder.frame.contains($0.role)
        }
        func fits(_ e: Element) -> Bool { w.kind.map { $0 == e.kind || $0.covers(e.kind, e) } ?? true }
        if w.this, w.nth == nil, w.before.isEmpty {
            let chosen = all.filter { $0.state == "selected" && fits($0) }
            if !chosen.isEmpty { return chosen }
            if let last,
                let e = all.first(where: { $0.role == last.role && $0.names == last.names && fits($0) })
            {
                return [e]
            }
            return world.snapshot.get(world.snapshot.focus).flatMap { fits($0) ? [$0] : nil }
        }
        guard w.kind != nil || w.nth != nil || !w.before.isEmpty else { return nil }
        let kind = w.kind ?? (w.nth != nil ? .row : .button)
        var list = all.filter {
            kind == $0.kind || (kind == .button && $0.active && kind.covers($0.kind, $0))
        }
        if kind == .row, list.isEmpty { list = all.filter { $0.kind == .link } }
        if w.nth == nil {
            // Neither 点按钮 nor 点左边的 says enough when several fit.
            if w.before.isEmpty { return list.count == 1 ? list : nil }
            if w.kind == nil { return extreme(list, w.before).map { [$0] } }
        }
        return list.isEmpty ? nil : list
    }
    /// A control and the text inside it often repeat the same name. Keep the control.
    private func collapse(_ list: [Element]) -> [Element] {
        list.enumerated().filter { i, e in
            !list.enumerated().contains { j, f in
                guard f.id != e.id, f.place == e.place, f.rect.contains(e.center) else { return false }
                return f.active == e.active ? j < i && f.rect.contains(e.rect) : f.active
            }
        }.map(\.element)
    }
    private func plan(_ verb: Verb?, _ e: Element, _ times: Int) -> Result {
        let name = e.label.isEmpty ? "这个控件" : "「\(e.label)」"
        guard e.enabled else { return .blocked("\(name)现在不可用") }
        func go(_ op: Op, _ times: Int = 1) -> Result { .plans([Plan(Action(op, times: times), e)]) }
        if e.place == .app {
            switch verb {
            case .quit, .close: return e.state == "running" ? go(.quit) : .blocked("\(name)没有在运行")
            case .hide: return e.state == "running" ? go(.hide) : .blocked("\(name)没有在运行")
            default: return go(.open)
            }
        }
        let toggle = e.kind == .toggle && e.role != "AXRadioButton"
        // One click selects a file or a message, two open it.
        if verb == .open, !e.active, e.kind == .image || inRow(e), !beside(e) { return go(.doubleClick) }
        switch verb {
        case .open where toggle && e.state == "1": return .done("\(name)已经是打开的")
        case .close where toggle: return e.state == "0" ? .done("\(name)已经是关闭的") : go(.press)
        case .close, .quit, .hide: return .blocked("\(name)不能这样关闭")
        case .double: return go(.doubleClick)
        case .right: return go(.rightClick)
        case .hover: return go(.hover)
        case .focus: return go(.focus)
        case nil, .press, .open, .launch: return e.kind == .field ? go(.focus) : go(.press, times)
        }
    }
    private func up(_ e: Element, _ role: String) -> Bool {
        var e = e
        for _ in 0..<12 {
            if e.role == role { return true }
            guard let next = world.snapshot.get(e.parent) else { return false }
            e = next
        }
        return false
    }
    /// A place in the sidebar opens with a single click.
    private func beside(_ e: Element) -> Bool {
        var next = world.snapshot.get(e.parent)
        for _ in 0..<12 {
            guard let p = next else { return false }
            if ["sidebar", "边栏"].contains(where: key(p.label).contains) { return true }
            next = world.snapshot.get(p.parent)
        }
        return false
    }
    private func inRow(_ e: Element) -> Bool { up(e, "AXRow") || up(e, "AXCell") }
    private func inMenu(_ verb: Verb?, _ w: Want, _ times: Int, loose: Bool) -> [Found] {
        let menus = world.menu.elements.filter { $0.role == "AXMenuBarItem" }
        let top = Index(menus, world.names)
        let owners = top.named(w.inside) + top.translated(w.inside) + (top.sounding(w.inside)?.1 ?? [])
        guard let owner = owners.first else { return [] }
        let items = Index(
            world.menu.elements.filter { $0.path.first == owner.label && $0.id != owner.id }, world.names)
        let list =
            loose
            ? (items.sounding(w.name)?.1 ?? items.resembling(w.name))
            : items.named(w.name).isEmpty ? items.translated(w.name) : items.named(w.name)
        return list.map { ((loose ? Finder.guess : 0), plan(verb, $0, times)) }
    }

    // MARK: Which one of several

    private enum Narrowed {
        case one(Element)
        case many([Element])
        case plans
    }
    private func narrow(_ list: [Element], _ w: Want) -> Narrowed {
        guard !list.isEmpty else { return .plans }
        if !w.after.isEmpty, list.count == 1 {
            // 分享下面的按钮: there is only one 分享, so the position leads away from it.
            return beside(list[0], w.after, w.kind).map(Narrowed.one) ?? .plans
        }
        let sides = w.before + w.after
        if let n = w.nth {
            guard !world.snapshot.partial, let line = ordered(list, sides) else { return .many(list) }
            let i = n > 0 ? n - 1 : line.count + n
            return line.indices.contains(i) ? .one(line[i]) : .many(list)
        }
        guard list.count > 1 else { return .one(list[0]) }
        guard !sides.isEmpty else { return .many(list) }
        guard !world.snapshot.partial, let best = extreme(list, sides) else { return .many(list) }
        return .one(best)
    }
    /// The candidate ahead of every other one on each requested side and behind on none. Disabled ones
    /// count too, otherwise "the right one" silently becomes the left one.
    private func extreme(_ list: [Element], _ sides: [Side]) -> Element? {
        if sides.contains(.middle) {
            guard list.count % 2 == 1, let line = ordered(list, []) else { return nil }
            return line[line.count / 2]
        }
        func lead(_ a: Element, _ b: Element) -> [Double] {
            sides.compactMap { s in
                let across = max(1, min(a.rect.width, b.rect.width))
                let along = max(1, min(a.rect.height, b.rect.height))
                switch s {
                case .left: return (b.center.x - a.center.x) / across
                case .right: return (a.center.x - b.center.x) / across
                case .up: return (b.center.y - a.center.y) / along
                case .down: return (a.center.y - b.center.y) / along
                default: return nil
                }
            }
        }
        return list.first { a in
            list.allSatisfy { b in
                guard a.id != b.id else { return true }
                let v = lead(a, b)
                return (v.max() ?? 0) >= 0.5 && (v.min() ?? 0) > -0.5
            }
        }
    }
    /// Counting needs one row, one column or a regular grid.
    private func ordered(_ list: [Element], _ sides: [Side]) -> [Element]? {
        var rows = [[Element]]()
        for e in list.sorted(by: { $0.center.y < $1.center.y }) {
            if let r = rows.last?.first, abs(r.center.y - e.center.y) < min(r.rect.height, e.rect.height) / 2
            {
                rows[rows.count - 1].append(e)
            } else {
                rows.append([e])
            }
        }
        rows = rows.map { $0.sorted { $0.center.x < $1.center.x } }
        for r in rows.dropFirst() {
            guard r.count <= rows[0].count else { return nil }
            for (a, b) in zip(rows[0], r)
            where abs(a.center.x - b.center.x) > max(a.rect.width, b.rect.width) / 2 { return nil }
        }
        for r in rows.dropLast() where r.count != rows[0].count { return nil }
        let line = Array(rows.joined())
        return sides.contains(.right) || sides.contains(.down) ? line.reversed() : line
    }
    private func beside(_ e: Element, _ sides: [Side], _ kind: Kind?) -> Element? {
        let near = world.snapshot.elements.filter { f in
            guard f.id != e.id, f.place == .window, f.path.isEmpty, f.names != e.names,
                !f.rect.contains(e.center), !e.rect.contains(f.center)
            else { return false }
            guard kind.map({ $0 == f.kind || $0.covers(f.kind, f) }) ?? f.active else { return false }
            return sides.allSatisfy { s in
                let across = min(f.rect.maxX, e.rect.maxX) - max(f.rect.minX, e.rect.minX) > 0
                let along = min(f.rect.maxY, e.rect.maxY) - max(f.rect.minY, e.rect.minY) > 0
                switch s {
                case .left: return f.center.x < e.rect.minX && (along || sides.count > 1)
                case .right: return f.center.x > e.rect.maxX && (along || sides.count > 1)
                case .up: return f.center.y < e.rect.minY && (across || sides.count > 1)
                case .down: return f.center.y > e.rect.maxY && (across || sides.count > 1)
                default: return true
                }
            }
        }.map { (hypot($0.center.x - e.center.x, $0.center.y - e.center.y), $0) }.sorted { $0.0 < $1.0 }
        guard let first = near.first, near.count == 1 || near[1].0 > first.0 * 1.2 else { return nil }
        return first.1
    }

    // MARK: Commands, text, scrolling, dragging

    private func command(_ c: Command, _ times: Int = 1) -> Found? {
        let strike = Plan(Action(.key, chord: c.chord, times: times))
        switch c.part {
        case .hide?: if let e = world.front { return (3, .plans([Plan(Action(.hide), e)])) }
        case .quit?: if let e = world.front { return (3, .plans([Plan(Action(.quit), e)])) }
        case .recent?:
            return (3, world.previous.map { .plans([Plan(Action(.open), $0)]) } ?? .blocked("没有别的应用可以切换"))
        // A page can also fill its window, which only Escape undoes.
        case .wayBack? where !world.snapshot.full:
            return (3, .plans([Plan(Action(.key, chord: Chord("escape")))]))
        case let part?:
            let role = [
                .close: "AXCloseButton", .minimize: "AXMinimizeButton", .zoom: "AXZoomButton",
                .fullScreen: "AXFullScreenButton", .wayBack: "AXFullScreenButton",
            ][part]
            if let e = world.snapshot.elements.first(where: { $0.role == role && $0.enabled }) {
                return (3, .plans([Plan(Action(.press), e)]))
            }
        case nil:
            // 后退一页 is the button that this app calls Back.
            for name in c.names.map(key) {
                let list = collapse(
                    (screen.named(name) + screen.translated(name)).filter { $0.active && $0.enabled })
                if list.count == 1 { return (3, .plans([Plan(Action(.press, times: times), list[0])])) }
            }
            // Many players have one button for both, 播放/暂停.
            let both = collapse(
                world.snapshot.elements.filter { e in
                    let parts = e.label.split(separator: "/").map { key(String($0)) }
                    return e.role == "AXButton" && e.enabled && parts.count == 2
                        && parts.contains { c.names.map(key).contains($0) }
                })
            if both.count == 1 { return (3, .plans([Plan(Action(.press, times: times), both[0])])) }
        }
        if c.system { return (4, .plans([strike])) }
        /// The menu item with one of the names, trying the most fitting name first.
        func item(_ fits: (Element) -> Bool = { _ in true }) -> Element? {
            // The menu is only read now and then, so the way back may still be listed as the way in.
            let names = c.names + (c.part == .wayBack ? ["enter full screen", "进入全屏幕"] : [])
            for n in names.map(key) {
                let list = world.menu.named(n) + world.menu.translated(n)
                if let e = list.first(where: { $0.role != "AXMenuBarItem" && fits($0) }) { return e }
            }
            return nil
        }
        func same(_ e: Element) -> Bool { !c.chord.key.isEmpty && e.chord == c.chord }
        if let e = item(same) ?? (c.fixed ? world.menu.elements.first(where: same) : nil) ?? item() {
            let press = Plan(Action(.press, times: times), e)
            return (4, e.enabled ? .plans([press]) : .blocked("「\(e.label)」现在不可用"))
        }
        // The standard shortcuts also work in many apps that do not list them.
        guard c.fixed, !c.chord.key.isEmpty else { return (9, .blocked("这个应用没有「\(c.names[0])」")) }
        return (4, .plans([strike]))
    }
    private var fields: [Element] {
        world.snapshot.elements.filter {
            $0.kind == .field && $0.place == .window && $0.path.isEmpty && !$0.secure
        }
    }
    private func type(_ text: String, _ field: String, _ submit: Bool, loose: Bool) -> [Found] {
        let action = Action(.type, text: text, submit: submit)
        if field.isEmpty {
            guard !loose else { return [] }
            if let f = world.snapshot.get(world.snapshot.focus) {
                return [(1, f.secure ? .blocked("密码请自己输入") : .plans([Plan(action, f)]))]
            }
            let all = fields.filter(\.enabled)
            let own = all.filter { !addressed($0) }
            let list = own.isEmpty ? all : own
            // Without any field the keys go to the window, which is how a calculator or a game is used.
            return [(1, .plans(list.isEmpty ? [Plan(action)] : list.map { Plan(action, $0) }))]
        }
        var out = [Found]()
        let pool = Finder(World(limited(to: fields), names: world.names), last: last)
        for a in Reader.points(field) + [.point(nil, named(field), times: 1)] {
            guard case .point(let v, let w, _) = a, v == nil || v == .press, w.kind == nil || w.kind == .field
            else { continue }
            for f in pool.point(nil, w, 1, loose: loose) {
                if case .plans(let list) = f.result {
                    let targets = list.compactMap(\.target).filter { $0.place == .window }
                    if !targets.isEmpty { out.append((f.cost + 1, .plans(targets.map { Plan(action, $0) }))) }
                }
            }
        }
        return out
    }
    private func limited(to list: [Element]) -> Snapshot {
        var s = world.snapshot
        s.elements = list
        return s
    }
    private func named(_ name: String) -> Want {
        var w = Want()
        w.name = name
        return w
    }
    /// Where a browser takes addresses. Nobody writes a message there.
    private func addressed(_ f: Element) -> Bool {
        (f.names + f.names.flatMap(world.names.others)).map(key).contains { n in
            ["address", "地址", "网址"].contains(where: n.contains)
        }
    }
    var onPage: Bool {
        world.snapshot.elements.contains { $0.role == "AXWebArea" } || fields.contains(where: addressed)
    }

    func matchesSite(_ scope: String) -> Bool {
        let names = [world.snapshot.title] + (world.front?.names ?? [])
        let wanted = Sound.of(scope).joined()
        for name in names where !name.isEmpty {
            let label = key(name)
            if label.contains(scope) || (wanted.count >= 4 && Sound.of(label).joined().contains(wanted)) { return true }
            // A spoken initial followed by 站 can refer to the brand in a page title.
            guard scope.hasSuffix("站"), scope.count == 2, let initial = Sound.of(scope).first else { continue }
            let parts = name.components(separatedBy: CharacterSet(charactersIn: "-_｜| ·—()（）"))
            if parts.contains(where: { part in
                let brand = Sound.of(key(part)).joined()
                guard brand.count >= 4, brand.hasPrefix(initial) else { return false }
                return initial.count > 1 || brand.dropFirst(2).contains(initial)
            }) { return true }
        }
        return false
    }

    /// Scoped searches must never fall back to a browser address bar or an arbitrary text field.
    func siteSearch(_ query: String) -> Plan? {
        let candidates = fields.filter { f in
            guard f.enabled, !f.secure, !f.hidden, !addressed(f), !up(f, "AXToolbar") else { return false }
            return f.role == "AXSearchField" || f.names.map(key).contains { $0.contains("搜索") || $0.contains("search") }
        }
        if candidates.isEmpty {
            let focused = fields.filter { f in
                f.id == world.snapshot.focus && f.enabled && !f.hidden && !addressed(f)
                    && up(f,"AXWebArea") && !up(f,"AXToolbar") && f.role == "AXTextField"
                    && !f.secure && (f.center.y < world.snapshot.bounds.minY + world.snapshot.bounds.height * 0.3
                        || world.snapshot.elements.contains { b in
                            b.kind == .button && !b.hidden && b.enabled && up(b,"AXWebArea")
                                && abs(b.center.y - f.center.y) < 32 && abs(b.rect.minX - f.rect.maxX) < 100
                                && b.names.contains { key($0).hasPrefix("搜索") || key($0).hasPrefix("search") }
                        })
            }
            if let field = focused.first, field.names.isEmpty {
                return Plan(Action(.type, text: query, submit: true), field)
            }
        }
        let focused = candidates.first { $0.id == world.snapshot.focus }
        guard let field = focused ?? (candidates.count == 1 ? candidates.first : nil) else { return nil }
        return Plan(Action(.type, text: query, submit: true, harmless: true), field)
    }
    private func search(_ text: String) -> [Found] {
        let action = Action(.type, text: text, submit: true, harmless: true)
        let words = ["搜索", "搜寻", "查找", "检索", "search", "find", "address", "地址", "网址"]
        let list = fields.filter { f in
            guard f.enabled else { return false }
            if f.role == "AXSearchField" { return true }
            let all = (f.names + f.names.flatMap(world.names.others)).map(key)
            return all.contains { n in words.contains(where: n.contains) }
        }
        func inToolbar(_ e: Element) -> Bool { up(e, "AXToolbar") }
        // The field of the page itself comes before the one of the browser.
        func ours(_ f: Element) -> Bool { f.enabled && !inToolbar(f) && !addressed(f) }
        var own = list.filter(ours)
        // Many pages do not name their field. When it is the only one, or the only one near the top, it is clear
        // what it is for. Without a browser it could just as well send a message.
        if own.isEmpty {
            let all = fields.filter(ours)
            let top = world.snapshot.bounds.minY + world.snapshot.bounds.height * 0.3
            let high = all.filter { up($0, "AXWebArea") && $0.center.y < top }
            if high.count == 1 {
                own = high
            } else if all.count == 1, list.contains(where: addressed) {
                own = all
            }
        }
        if onPage && own.isEmpty { return [(3, .blocked("未找到站内搜索框，未向外搜索"))] }
        let pool = own.isEmpty ? list : Array(own)
        let best = pool.first { $0.id == world.snapshot.focus }.map { [$0] } ?? pool
        return [(3, .plans(best.isEmpty ? [Plan(Action(.web, text: text))] : best.map { Plan(action, $0) }))]
    }
    private func scroll(_ s: Scroll, _ sides: [Side], _ times: Int) -> [Found] {
        let areas = world.snapshot.elements.filter {
            $0.kind == .area && $0.role != "AXWindow" && $0.path.isEmpty && $0.rect.height > 60
                && $0.rect.width > 60
        }
        let action = Action(.scroll, scroll: s, times: times)
        // The list in a scroll area is as long as all of its rows. Only what can be seen of it counts.
        let bounds = world.snapshot.bounds
        func size(_ e: Element) -> Double {
            let r = bounds.isEmpty ? e.rect : e.rect.intersection(bounds)
            return r.isNull ? 0 : r.width * r.height
        }
        // Nested areas, such as a web page in its scroll view, are one thing to the person.
        let outer = areas.filter { a in
            !areas.contains { $0.id != a.id && $0.rect.contains(a.rect) && size($0) > size(a) }
        }
        if !sides.isEmpty {
            guard let e = outer.count == 1 ? outer[0] : extreme(outer, sides) else {
                return [(4, .blocked("分不清是哪个区域"))]
            }
            return [(4, .plans([Plan(action, e)]))]
        }
        // Where the cursor is, but nobody means the narrow list at the side after picking something there.
        let focus = world.snapshot.get(world.snapshot.focus)
        let most = outer.max { size($0) < size($1) }
        let target =
            focus.flatMap { f in
                outer.first { $0.rect.contains(f.center) && size($0) > max(40_000, size(most!) / 3) }
            } ?? most
        // Without a known scroll area the middle of the window is the best place to try.
        return [(4, .plans([Plan(action, target)]))]
    }
    private func drag(_ from: String, _ to: String, loose: Bool) -> [Found] {
        func find(_ phrase: String, _ elements: [Element]) -> (Int, [Element])? {
            // Places in other windows only count for dragging, so here they are like any other.
            var s = limited(
                to: elements.map { e in
                    var e = e
                    e.path = []
                    return e
                })
            s.focus = nil
            let pool = Finder(World(s, names: world.names), last: last)
            var best: (Int, [Element])?
            for a in Reader.points(key(phrase)) + [.point(nil, named(key(phrase)), times: 1)] {
                guard case .point(let v, let w, _) = a, v == nil || v == .press else { continue }
                for f in pool.point(.hover, w, 1, loose: loose) {
                    guard case .plans(let list) = f.result, f.cost < best?.0 ?? 1000 else { continue }
                    best = (f.cost, list.compactMap(\.target))
                }
            }
            return best
        }
        let here = world.snapshot.elements.filter { $0.place == .window && $0.path.isEmpty }
        let source = from.isEmpty ? (0, here.filter { $0.state == "selected" }) : find(from, here)
        guard let source, source.1.count == 1, let s = source.1.first else {
            return from.isEmpty && !loose ? [(1, .blocked("先选中要拖的东西，或者说出它的名字"))] : []
        }
        guard let end = find(to, world.snapshot.elements.filter { $0.id != s.id && $0.place == .window })
        else { return [] }
        let ends = end.1.compactMap { world.snapshot.get($0.id) }
        return [(1 + max(source.0, end.0), .plans(ends.map { Plan(Action(.drag), s, to: $0) }))]
    }

    // MARK: Steps chosen by the model

    /// Players on web pages often do not list their progress bar, but they show 0:12 and 4:36 next to each
    /// other: where it is, and how long it takes.
    public var playing: (at: Double, total: Double)? {
        func seconds(_ text: String) -> Double? {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard (2...3).contains(parts.count), let first = parts[0], (0...9999).contains(first),
                  parts.dropFirst().allSatisfy({ (0...59).contains($0 ?? -1) }) else { return nil }
            return Double(parts.reduce(0) { $0 * 60 + $1! })
        }
        var times = [(at: Double, total: Double)]()
        let shown = world.snapshot.elements.filter { $0.place == .window && !$0.label.isEmpty }
        for e in shown {
            let both = e.label.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            if both.count == 2, let a = seconds(both[0]), let b = seconds(both[1]) { times.append((a, b)) }
            guard let a = seconds(e.label) else { continue }
            for f in shown where f.rect.minX > e.rect.minX && f.rect.minX - e.rect.maxX < 40 {
                if abs(f.center.y - e.center.y) < 8, let b = seconds(f.label) { times.append((a, b)) }
            }
        }
        return times.first { $0.total >= $0.at && $0.total > 0 }
    }
    var progressSlider: Element? {
        let sliders = world.snapshot.elements.filter { e in
            e.kind == .slider && e.enabled && !e.secure && !e.hidden &&
                ["进度", "时间轴", "seek", "playback", "position", "timeline", "progress"]
                    .contains(where: e.label.lowercased().contains)
        }
        return sliders.count == 1 ? sliders[0] : nil
    }

    /// Accept a position only in a media context, with no second drag endpoint.
    func positionRequest(_ words: String) -> Outcome? {
        let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count < 48, playing != nil || progressSlider != nil,
           ["播放","跳到","拖到","调到","视频","我说","快进到","退到","从"].contains(where: t.contains),
           let r = t.range(of: #"[0-9]{1,3}分钟(?:[0-9]{1,2}秒)?|[0-9]{1,4}秒"#, options: .regularExpression) {
            let units = String(t[r])
            let numbers = units.split { !$0.isNumber }.compactMap { Int($0) }
            guard let first = numbers.first else { return nil }
            let seconds = units.contains("分钟") ? first * 60 + (numbers.dropFirst().first ?? 0) : first
            let spot = String(format: "%d:%02d", seconds / 60, seconds % 60)
            if let bar = progressSlider { return .act(Plan(Action(.slide, text: spot), bar)) }
            return seek(spot) ?? .blocked("当前播放时间或时长不明确，未跳转")
        }
        guard t.count < 48, let range = t.range(
            of: #"^(把)?(视频|播放|影片|音频|进度条|进度|播放进度)?(拖|跳|拉|调|移动|快进)到\s*"#,
            options: .regularExpression) else { return nil }
        var spot = String(t[range.upperBound...])
        for tail in ["的位置", "的地方", "处"] where spot.hasSuffix(tail) { spot.removeLast(tail.count) }
        if ["中间", "一半", "正中间"].contains(spot) { spot = "50%" }
        guard spot.range(of: #"^([0-9]{1,3}%|[0-9]{1,3}:[0-5][0-9])$"#, options: .regularExpression) != nil,
              Chord.share(spot, of: 86_400) != nil else { return nil }
        if let bar = progressSlider { return .act(Plan(Action(.slide, text: spot), bar)) }
        return seek(spot)
    }

    /// Arrow-key seeking is approximate. Verify the displayed time before claiming success.
    func seek(_ spot: String) -> Outcome? {
        guard let (at, total) = playing, let share = Chord.share(spot, of: total) else { return nil }
        let far = share * total - at
        let n = Int((abs(far) / 5).rounded())
        if n == 0 { return .say("已经在那里了") }
        guard n <= 60 else { return .blocked("太远了，要按 \(n) 次方向键") }
        guard world.snapshot.get(world.snapshot.focus)?.kind != .field else { return nil }
        var plan = Plan(Action(.key, chord: Chord(far > 0 ? "right" : "left"), times: n))
        plan.seekSeconds = share * total
        return .act(plan)
    }

    /// What the step means on this screen. It goes through the same checks as a phrase that was understood by
    /// itself. Nil when the words were not meant for this Mac.
    func take(_ s: Step, _ scene: Scene, _ words: String) -> Outcome? {
        func item(_ name: String?) -> Element? {
            guard let e = scene.targets.first(where: { $0.name == name })?.element else { return nil }
            // The window may have been read again since the model saw it.
            if let exact = world.snapshot.get(e.id), exact.role == e.role, exact.label == e.label { return exact }
            return world.snapshot.elements.first {
                $0.role == e.role && $0.label == e.label
                    && hypot($0.center.x - e.center.x, $0.center.y - e.center.y) < 40
            } ?? e
        }
        func go(_ verb: Verb) -> Outcome {
            guard let e = item(s.text) else { return .blocked(Finder.lost) }
            return outcome([(0, plan(verb, e, 1))]) ?? .blocked(Finder.lost)
        }
        switch s.action {
        case "click": return go(.press)
        case "hover": return go(.hover)
        case "volume":
            guard let n = Int(s.text), (0...100).contains(n) else { return .blocked("音量范围是 0 到 100") }
            guard Reader.volume(words) == n else { return .blocked("未核实指定的音量百分比") }
            return .act(Plan(Action(.volume, text: String(n))))
        case "double": return go(.double)
        case "right": return go(.right)
        case "drag":
            guard let a = item(s.text), let b = item(s.to), a.id != b.id else { return .blocked(Finder.lost) }
            // Nobody drags a button without saying so. A place such as 一半 is not another thing.
            let named = (a.names + b.names).contains { Finder.shared(key(words), key($0)) >= 2 }
            guard named || a.kind != .button else { return .blocked(Finder.lost) }
            return .act(Plan(Action(.drag), a, to: b))
        case "slide":
            guard let e = item(s.text), e.kind == .slider || e.role == "seen",
                Chord.share(s.to ?? "", of: 86_400) != nil
            else {
                return .blocked(Finder.lost)
            }
            return .act(Plan(Action(.slide, text: s.to!), e))
        case "type", "search":
            let submit = s.action == "search"
            if let name = s.field {
                guard let e = item(name), e.kind == .field, !e.secure, e.enabled, !e.hidden else {
                    return .blocked(Finder.lost)
                }
                if submit, Reader.siteSearch(words) != nil, addressed(e) || up(e, "AXToolbar") {
                    return .blocked("目标不是站内搜索框")
                }
                return .act(Plan(Action(.type, text: s.text, submit: submit, harmless: submit && e.role == "AXSearchField"), e))
            }
            return submit ? outcome(search(s.text)) : outcome(type(s.text, "", false, loose: false))
        case "go": return .act(Plan(Action(.web, text: s.text)))
        case "calc": return calculate(s.text) ?? .blocked(Finder.lost)
        case "key":
            let parts = s.text.components(separatedBy: " x")
            guard let chord = Chord(written: parts[0]) else { return .blocked(Finder.lost) }
            return .act(
                Plan(
                    Action(.key, chord: chord, times: min(60, parts.dropFirst().first.flatMap(Int.init) ?? 1))
                ))
        case "scroll":
            let ways: [String: Scroll] = [
                "up": Scroll(0, -1), "down": Scroll(0, 1), "left": Scroll(-1, 0), "right": Scroll(1, 0),
                "top": Scroll(0, -1, 0), "bottom": Scroll(0, 1, 0),
            ]
            let parts = s.text.split(separator: " ")
            guard let first = parts.first, var move = ways[String(first)] else { return nil }
            if parts.count == 2, parts[1].last == "%", let percent = Int(parts[1].dropLast()), (1...99).contains(percent) {
                move.percent = percent
            }
            return outcome(scroll(move, [], 1))
        case "open", "quit", "hide":
            let name = key(s.text)
            let list = [world.apps.named(name), world.apps.translated(name)]
            guard let app = list.first(where: { !$0.isEmpty })?.first else {
                return .blocked("没有找到「\(s.text)」")
            }
            return outcome([(0, plan(s.action == "open" ? .open : s.action == "hide" ? .hide : .quit, app, 1))])
        case "say": return .say(s.text)
        default: return nil
        }
    }
    private func calculate(_ text: String) -> Outcome? {
        guard let sum = Sum.of(text) else { return nil }
        // A window full of digits is a calculator, whatever it is called.
        let digits = Set(world.snapshot.elements.filter(\.active).map(\.label))
        return "0123456789".allSatisfy({ digits.contains(String($0)) })
            ? .act(Plan(Action(.type, text: sum.text, submit: true, harmless: true)))
            : .say("\(sum.text) = \(sum.value)")
    }
    private static let lost = "这里没有找到"

    // MARK: Words nobody could place

    func miss(_ phrase: String) -> Miss { miss(phrase, Reader.read(phrase)) }
    private func miss(_ phrase: String, _ asks: [Ask]) -> Miss {
        let k = key(phrase)
        var name = k
        var start = 0
        var verb = false
        // What stands before the name goes, what follows it may well be part of it.
        for case .point(let v, let w, _) in asks where !w.name.isEmpty {
            guard let r = k.range(of: w.name) else { continue }
            let at = k.distance(from: k.startIndex, to: r.lowerBound)
            if w.name.count > 1 || k.count < 3, at > start || (at == start && w.name.count > name.count) {
                (name, start) = (w.name, at)
            }
            verb = verb || v != nil
        }
        return Miss(phrase: phrase, name: name, verb: verb)
    }
}
