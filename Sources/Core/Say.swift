import Foundation

extension Plan {
    /// How much a mistake would cost. Decides who may confirm the plan, not whether it is understood.
    public enum Risk: Sendable { case none, normal, grave }
    public var risk: Risk {
        switch action.op {
        case .scroll, .hover, .focus, .rightClick, .open, .hide, .web, .slide: return .none
        case .key:
            let harmless = [
                "tab", "escape", "left", "right", "up", "down", "pageup", "pagedown", "home", "end",
                "volumeup", "volumedown", "mute", "unmute", "play", "pause", "next", "previous", "brighter",
                "darker",
            ]
            return harmless.contains(action.chord!.key) || Plan.views.contains(action.chord!)
                ? .none : .normal
        case .press where target?.role == "AXMenuBarItem": return .none
        // Text that is typed can be taken back, text that is sent cannot.
        case .type where !action.submit || action.harmless: return .none
        case .press where target?.place == .menu && target?.chord.map(Plan.views.contains) == true:
            return .none
        default:
            // The title of an article or a video may contain any word.
            let words = [target, to].compactMap { $0 }.flatMap { $0.names }
                .filter { target?.kind != .link || $0.count <= 16 }.map { " \(key($0)) " }
            return Plan.grave.contains { g in words.contains { $0.contains(g.first!.han ? g : " \(g) ") } }
                ? .grave : .normal
        }
    }
    /// Something new, a copy, another view. Nothing is lost by them, so nobody has to agree first.
    private static let views: Set<Chord> = {
        let plain = "tnfaclgmh0=-,`[]".map { Chord(String($0), .command) }
        return Set(plain).union([
            Chord("3", [.command, .shift]), Chord("4", [.command, .shift]), Chord("5", [.command, .shift]),
            Chord("t", [.command, .shift]), Chord("n", [.command, .shift]), Chord("f11"),
            Chord("space", .command),
            Chord("tab", .command), Chord("tab", .control), Chord("tab", [.control, .shift]),
            Chord("f", [.command, .control]), Chord("up", .control), Chord("down", .control),
            Chord("left", .control), Chord("right", .control),
        ])
    }()
    /// Words for steps that are hard to take back. Missing one only means that a voice can confirm it.
    private static let grave = [
        "删除", "移除", "清空", "抹掉", "废纸篓", "发送", "提交", "发布", "购买", "支付", "付款", "转账", "下单", "结账", "订阅", "注销",
        "退出登录", "卸载", "还原", "重置", "授权", "同意", "允许", "上传", "安装", "重新启动", "关机", "delete", "remove", "erase",
        "trash", "send",
        "submit", "publish", "post", "buy", "purchase", "pay", "checkout", "place order", "transfer",
        "subscribe", "log out", "sign out", "uninstall", "reset", "restart", "shut down", "authorize",
        "agree", "allow", "upload", "install", "format",
    ]
    /// The page behind bilibili.com or https://github.com/x. Nil for words to look up.
    public static func address(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.contains(" "), t.allSatisfy(\.isASCII),
            let url = URL(string: t.contains("://") ? t : "https://" + t), let host = url.host(),
            ["http", "https"].contains(url.scheme), host.split(separator: ".").count > 1,
            host.split(separator: ".").last!.contains(where: \.isLetter), url.user() == nil
        else { return nil }
        return url
    }
    /// The plan in one line, as the person would say it.
    public var words: String {
        func name(_ e: Element?) -> String { e.map { $0.label.isEmpty ? $0.called : "「\($0.label)」" } ?? "" }
        let times = action.times > 1 ? " \(action.times) 次" : ""
        switch action.op {
        case .press:
            if let e = target, e.place == .menu { return "菜单 " + e.path.joined(separator: " › ") + times }
            return "点击\(name(target))\(times)"
        case .doubleClick: return "双击\(name(target))"
        case .rightClick: return "右键点\(name(target))"
        case .hover: return "把鼠标移到\(name(target))"
        case .focus: return "把光标放进\(name(target))"
        case .drag: return "把\(name(target))拖到\(name(to))"
        case .open: return "打开\(name(target))"
        case .quit: return "退出\(name(target))"
        case .hide: return "隐藏\(name(target))"
        case .key:
            let chord = action.chord!
            // 截图 says more than ⇧⌘3. The plain keys keep their own names.
            if !["delete", "escape"].contains(chord.key),
                let c = Command.all.first(where: { $0.system && $0.chord == chord })
            {
                return c.names[0] + times
            }
            return "按 \(chord.symbol)\(times)"
        case .type:
            let into = target.map { $0.label.isEmpty ? "" : "到\(name($0))" } ?? ""
            return "输入「\(action.text!)」\(into)\(action.submit ? "并回车" : "")"
        case .web: return "\(Plan.address(action.text!) == nil ? "上网搜" : "打开网址")「\(action.text!)」"
        case .slide: return "把\(name(target))调到 \(action.text!)"
        case .scroll:
            let s = action.scroll!
            let way = s.y > 0 ? "下" : s.y < 0 ? "上" : s.x > 0 ? "右" : "左"
            switch s.percent {
            case 0: return s.y != 0 ? "滚到最\(way)面" : "滚到最\(way)边"
            case ..<30: return "向\(way)滚一点\(times)"
            case ..<70: return "向\(way)滚半页\(times)"
            default: return "向\(way)滚一页\(times)"
            }
        }
    }
}

extension Element {
    /// Its name, or what kind of thing it is.
    public var called: String {
        if !label.isEmpty { return label }
        switch role {
        case "AXCloseButton": return "窗口的关闭按钮"
        case "AXMinimizeButton": return "窗口的最小化按钮"
        case "AXZoomButton": return "窗口的缩放按钮"
        case "AXFullScreenButton": return "窗口的全屏按钮"
        default: break
        }
        switch kind {
        case .field: return "输入框"
        case .row: return "这一行"
        case .link: return "这个链接"
        case .image: return "这张图"
        default: return "这个控件"
        }
    }
}

/// Short answers and control words, which mean the same on every screen.
public enum Reply: Equatable, Sendable {
    case confirm, cancel, wrong, stop, sleep
    case again(Int)
    case numbers, grid
    case number(Int)
    case request
    private static let table: [String: Reply] = {
        var out = [String: Reply]()
        for (reply, words) in [
            (
                Reply.confirm,
                "确定 确认 好 好的 好啊 好吧 对 对的 对对 是 是的 没错 可以 行 执行 就这个 就它 就是它 就是这个 点吧 ok okay yes yep sure confirm"
            ), (.cancel, "取消 算了 不要 不要了 不用了 不用 别 别点 放弃 不点了 隐藏编号 关闭编号 隐藏网格 关闭网格 cancel nevermind"),
            (.wrong, "不 不对 不是 错了 说错了 不是这个 不对不对 不不不 no wrong"), (.stop, "停 停下 停止 停一下 别动 住手 stop"),
            (
                .sleep,
                "停止听 停止听写 停止聆听 停止听取 别听了 不用听了 先别听 关闭麦克风 关掉麦克风 关麦 闭麦"
            ), (.again(1), "再来一次 再来一遍 再来 再来一下 重复 重复一次 再点一次 再点一下 再按一次 再试一次 继续 again repeat"),
            (.numbers, "编号 显示编号 显示数字 标号 查看编号 显示所有编号"), (.grid, "网格 显示网格 打开网格 查看网格"),
        ] { for w in words.split(separator: " ") { out[String(w)] = reply } }
        for (w, r) in [
            ("do it", Reply.confirm), ("go ahead", .confirm), ("never mind", .cancel),
            ("stop listening", .sleep), ("go to sleep", .sleep),
            ("one more time", .again(1)), ("do it again", .again(1)), ("show numbers", .numbers),
            ("show grid", .grid),
        ] { out[w] = r }
        return out
    }()
    /// Answers that count even when only their sound was right.
    static let spoken = ["确定", "确认", "好的", "可以", "取消", "算了", "停止", "不对", "不是", "继续"]
    public static func of(_ text: String) -> Reply {
        let k = key(text)
        if let r = table[k] { return r }
        if k.hasPrefix("停止听") || k.hasPrefix("别听") { return .sleep }
        if let r = k.range(of: "^(再重复|再来|再点|再按|再滚|重复|再)(该|这个|上个)?(命令|操作)?", options: .regularExpression),
            r.upperBound > k.startIndex
        {
            let rest = k[r.upperBound...]
            if rest.isEmpty, k.contains("重复") { return .again(1) }
            if let (n, tail) = numeral(rest), (1...20).contains(n), ["次", "遍", "下"].contains(tail) {
                return .again(n)
            }
        }
        for tail in ["吧", "了", "啊", "呀"] where k.hasSuffix(tail) {
            if let r = table[String(k.dropLast())] { return r }
        }
        for lead in ["第", "选第", "选择第", "点第", "选", "选择", "数字", "编号", "number ", "点", ""]
        where k.hasPrefix(lead) {
            // 第一个 is a number, 一个 is not.
            let tails = lead.contains("第") ? ["", "个", "号", "项"] : ["", "号"]
            guard let (n, rest) = numeral(k.dropFirst(lead.count)), (1...99).contains(n),
                tails.contains(String(rest))
            else { continue }
            return .number(n)
        }
        return .request
    }
    /// A chair, a cough or the keyboard often comes back from the recognizer as 嗯. It never means yes here.
    public static func noise(_ text: String) -> Bool {
        let k = key(text)
        return k.allSatisfy { "嗯呃额啊哦噢喔唔哎诶欸哼嘿 ".contains($0) } || ["um", "uh", "hm", "hmm", "mm"].contains(k)
    }
    /// 点右边，不，左边的: what was said before the correction, and what replaces it.
    public static func correction(_ text: String) -> (before: String, after: String)? {
        let k = key(text)
        for mark in ["不对不对", "不对", "不是", "说错了", "错了", "我是说", "应该是", "改成", "换成", "哦不", "啊不", "no ", "不"] {
            var from = k.startIndex
            while let r = k.range(of: mark, range: from..<k.endIndex) {
                from = r.upperBound
                var after = String(k[r.upperBound...])
                for w in ["是", "我要", "我说的是", "点的是"] where after.hasPrefix(w) {
                    after = String(after.dropFirst(w.count))
                }
                guard !after.isEmpty else { continue }
                // 不 is part of many names. It only corrects when a position or a new command follows.
                let turns = Reader.points(after).contains { a in
                    guard case .point(let v, let w, _) = a else { return false }
                    return w.name.isEmpty ? !w.bare : v != nil || !w.before.isEmpty
                }
                if turns || (mark.count > 1 && r.lowerBound == k.startIndex) {
                    return (
                        String(k[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                        after.trimmingCharacters(in: .whitespaces)
                    )
                }
            }
        }
        return nil
    }
    /// 点收藏算了 and 不要点收藏 ask for nothing.
    public static func negated(_ text: String) -> Bool {
        let k = key(text)
        return ["算了", "取消", "不要了", "别点了", "不点了", "不用了", "never mind"].contains(where: k.hasSuffix)
            || ["不要", "别", "先别", "不用", "不想", "等下", "等一下", "等等", "dont", "do not"].contains(where: k.hasPrefix)
    }
    private static let verbs =
        "(?=点|按|选|双击|右键|右击|输入|打字|搜|查|打开|启动|切|关|退出|往|向|滚|翻|拖|把|回|复制|粘贴|全选|保存|撤销|删|新建)"
    /// 然后点评论, said after a pause, goes on from what was asked before.
    static func next(_ text: String) -> String? { after(text).flatMap { asks($0) ? $0 : nil } }
    /// What follows a 然后 at the beginning, whatever it is.
    static func after(_ text: String) -> String? {
        guard
            let r = text.range(
                of: "^[ ,，。]*((然后再|然后|接着再|接着|随后|之后再)[ ,，]*|再" + verbs + "|(and )?then )",
                options: [.regularExpression, .caseInsensitive]), r.upperBound < text.endIndex
        else { return nil }
        return String(text[r.upperBound...])
    }
    /// 然后呢 and 然后他说 ask for nothing, and 按钮 is a thing although it begins with 按.
    private static func asks(_ step: String) -> Bool {
        if Command.named[key(step)] != nil { return true }
        var found = false
        for a in Reader.read(step) {
            guard case .point(let verb, let w, _) = a else { return true }
            if verb == nil, w.name.isEmpty, w.kind != nil { return false }
            found = found || verb != nil
        }
        return found
    }
    /// 打开 Chrome 搜索天气 has no word between its steps. Every place where one could end, the last first.
    static func joints(_ text: String) -> [(first: String, rest: String)] {
        text.indices.dropFirst().reversed().compactMap { i in
            let first = text[..<i].trimmingCharacters(in: .whitespaces)
            let rest = String(text[i...])
            guard rest.range(of: "^" + verbs, options: .regularExpression) != nil,
                !Reader.bare(first), !Finder.elliptic(first),
                asks(rest) || joints(rest).contains(where: { asks($0.first) })
            else { return nil }
            return (first, rest)
        }
    }
    /// 先点搜索框再输入猫: the first step and everything after it.
    public static func steps(_ text: String) -> (first: String, rest: String?) {
        var earliest: Range<String.Index>?
        for mark in [
            "[ ,，。]*(然后再|然后|接着再|接着|随后|之后再)[ ,，]*", "[ ,，。]*再" + verbs, "[ ,，]+and then ", "[ ,，]+then ",
        ] {
            if let r = text.range(of: mark, options: [.regularExpression, .caseInsensitive]),
                r.lowerBound > text.startIndex,
                r.upperBound < text.endIndex, r.lowerBound < earliest?.lowerBound ?? text.endIndex
            {
                earliest = r
            }
        }
        guard let r = earliest else { return (text, nil) }
        let first = String(text[..<r.lowerBound])
        // Whatever follows 输入 is text to type, not another step.
        if !Reader.typing(first).isEmpty { return (text, nil) }
        return (first, String(text[r.upperBound...]))
    }
}
