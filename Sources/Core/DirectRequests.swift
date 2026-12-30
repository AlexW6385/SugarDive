import Foundation

extension Reader {
    /// Restrict only a complete, literal key request. Never take a letter from
    /// dictation, a question, a negation or a longer sequence of instructions.
    static func literalKey(_ words: String) -> String? {
        let text = command(words).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let desktop = #"^(?:(?:请|你|帮我|给我|直接)*(?:回到|返回|切回|显示|回)(?:一下)?(?:主屏幕|桌面)(?:吧|啊|呀)?|(?:please )?(?:show|go to|return to|go back to) (?:the )?(?:desktop|home screen))[。.!！]?$"#
        if text.range(of: desktop, options: .regularExpression) != nil { return "f11" }
        let prefix = #"^(?:(?:不是[，, ]*(?:我是说|我说|我的意思是)[，, ]*)?(?:请|你|帮我|给我|直接)*(?:按|摁)(?:一下|下|一次)?\s*(?:键盘(?:上)?(?:的)?)?|(?:please )?(?:press|hit|tap)\s+(?:the\s+)?(?:key\s+)?)\s*"#
        guard let start = text.range(of: prefix, options: .regularExpression) else { return nil }
        var name = String(text[start.upperBound...])
            .replacingOccurrences(of: #"\s*(?:键|key)?(?:吧|啊|呀)?[。!！]?$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if name.count > 1 && name.last == "." { name.removeLast() }
        let aliases = ["空格":"space", "回车":"return", "退格":"delete", "向前删除":"forwarddelete",
                       "上方向":"up", "下方向":"down", "左方向":"left", "右方向":"right",
                       "逗号":",", "句号":".", "斜杠":"/", "反斜杠":"\\", "分号":";", "减号":"-",
                       "comma":",", "period":".", "slash":"/", "backslash":"\\", "semicolon":";", "equals":"="]
        name = aliases[name] ?? name
        if name.hasPrefix("f ") || ["forward delete","page up","page down"].contains(name) {
            name = name.replacingOccurrences(of: " ", with: "")
        }
        guard !name.contains(" "), !name.contains("+"), let chord = Chord(written: name),
              chord.mods.isEmpty, chord.key.count == 1 || Chord.spoken.contains(chord.key) else { return nil }
        return chord.key
    }

    static func openCopiedLink(_ text: String) -> Bool {
        key(text).range(of: #"^(请|帮我|给我|再|直接)*(去|打开|访问|前往|跳转到|转到|进入|去打开)(一下)?(这个|那个|我|你|刚才|刚刚|之前|已|复制|拷贝|过|好|了|剪贴板|里|上|的|网页)*(网址|链接|网页)(啊|吧|呀|呢)?$"#, options: .regularExpression) != nil
            && ["复制","拷贝","剪贴板"].contains(where: text.contains)
    }

    static func quitFront(_ text: String) -> Bool {
        key(text).range(of: #"^(不是这个(app|应用|软件))?(请|帮我|给我)?(把)?((这个|当前|当前的)(app|应用|应用程序|软件)(关掉|关闭|退出)|(关掉|关闭|退出)(这个|当前|当前的)(app|应用|应用程序|软件))(直接按q)?吧?$|^(quit|close) (this|the current) app$"#, options: .regularExpression) != nil
    }

    /// Keep punctuation until we know it is a whole percentage, never turn 1.5 into 15.
    static func volume(_ text: String) -> Int? {
        let raw = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"百分之?百(?=[。！!]?$)"#, with: "百分之一百", options: .regularExpression)
        if raw.range(of: #"^(?:把|将|系统|电脑|的)*(?:音量|声音)(?:调到|设为|设置为|调至)(?:一百|100)[。！!]?$"#, options: .regularExpression) != nil { return 100 }
        let pattern = #"^(?:请|帮我|给我|把|将|系统|电脑|的|please |set |the )*(?:音量|声音|volume)\s*(?:调到|调至|设置为|设为|设置到|设到|to)?\s*(?:百分之\s*([零一二两三四五六七八九十百0-9]{1,4})|([0-9]{1,3})\s*(?:%|％|percent))\s*[。！!]?$"#
        guard let match = raw.range(of: pattern, options: .regularExpression) else { return nil }
        let number = raw[match].replacingOccurrences(of: "百分之", with: "").filter { $0.isNumber || $0 == "两" }
        let digits = number == "零" ? "0" : Transcript.digits(number)
        guard let value = Int(digits), (0...100).contains(value) else { return nil }
        return value
    }

    static func tabCount(_ text: String) -> Int? {
        guard !text.contains("."), !text.contains("-"), !text.contains("−") else { return nil }
        guard text.contains("标签") || text.contains("选项卡") || text.lowercased().contains("tabs") else { return nil }
        let k = Transcript.digits(key(text))
            .replacingOccurrences(of: #"^(不是)?呃?把?(现在)?(最后|最右边的?)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "从最后开始$", with: "", options: .regularExpression)
        let pattern = #"^(请|帮我|给我|把|将|这|当前的)*(关闭|关掉|删除|删掉)?(这)?[0-9]+个?(标签页?|选项卡|标签也)(都|全部|全)?(关掉|关闭|删除|删掉|关了)?吧?$|^close (the )?[0-9]+ tabs$"#
        guard k.range(of: pattern, options: .regularExpression) != nil,
              ["关闭","关掉","关了","删除","删掉","close "].contains(where: k.contains) else { return nil }
        return Int(k.filter(\.isNumber))
    }
}

extension Snapshot {
    /// Chrome may expose identical tab strips under different parents, including offscreen copies.
    var readableTabs: [Element]? {
        guard !partial, !secret, !loading, window != 0,
              !elements.contains(where: { ["AXSheet", "AXDialog", "AXAlert"].contains($0.role) }) else { return nil }
        let tabs = (elements + hidden).filter { $0.kind == .tab && !$0.rect.isEmpty }
        let strips = Dictionary(grouping: tabs, by: \.parent).values
        guard let first = strips.first, first.filter({ $0.state == "1" || $0.state == "selected" }).count == 1,
              strips.allSatisfy({ group in
                  group.elementsEqual(first) { $0.label == $1.label && $0.state == $1.state }
              }) else { return nil }
        return first
    }
}

extension Reader {
    static func browserKey(_ text: String, context: TurnContext) -> (Chord, Int)? {
        let k = Transcript.digits(key(text)).replacingOccurrences(
            of: #"^(不是)?(我说|我是说)?(请|帮我|给我)?(再)?"#, with: "", options: .regularExpression)
        if k.range(of: #"^(新开|新建|打开)([0-9]+个?)?(新)?(标签页?|选项卡|表情页)$"#, options: .regularExpression) != nil {
            return (Chord("t", .command), Int(k.filter(\.isNumber)) ?? 1)
        }
        if context.tabTopic, ["新建1个","新开1个","建1个","开1个"].contains(k) {
            return (Chord("t", .command), 1)
        }
        if k.range(of: #"^(切换到|切到|换到|切换|去)?(左边?|右边?|上|下|前|后)(那|这|第)?1?个?(标签页?|选项卡|表情)$"#, options: .regularExpression) != nil {
            if k.hasSuffix("表情") && !context.tabTopic { return nil }
            return (Chord("tab", ["左","上","前"].contains(where: k.contains) ? [.control,.shift] : .control), 1)
        }
        return nil
    }
}

extension Snapshot {
    var lastTabSelected: Bool {
        guard let last = readableTabs?.max(by: { $0.center.x < $1.center.x }) else { return false }
        return last.state == "1" || last.state == "selected"
    }
}
