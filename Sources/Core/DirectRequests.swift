import Foundation

extension Reader {
    /// These are observations about an earlier action. Never pass them to the action model.
    static func feedback(_ text: String) -> Bool {
        let k = key(text)
        return k.range(of: #"^(不是|但是|可是|我|刚才|刚刚|你|又|并|啊|呀|哎)*(没让你|没有让你|没叫你|没说要|没要你|不是让你|只(关|开|点|删|做|打|调)了|怎么又|关多了|关少了|关错了|还没关|没关掉|没打开)"#, options: .regularExpression) != nil
            || ["you only ", "i didnt ask", "i did not ask", "you werent supposed"].contains(where: k.hasPrefix)
    }

    static func quitFront(_ text: String) -> Bool {
        key(text).range(of: #"^(不是这个(app|应用|软件))?(请|帮我|给我)?(把)?((这个|当前|当前的)(app|应用|应用程序|软件)(关掉|关闭|退出)|(关掉|关闭|退出)(这个|当前|当前的)(app|应用|应用程序|软件))吧?$|^(quit|close) (this|the current) app$"#, options: .regularExpression) != nil
    }

    /// Keep punctuation until we know it is a whole percentage, never turn 1.5 into 15.
    static func volume(_ text: String) -> Int? {
        let raw = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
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
        let pattern = #"^(请|帮我|给我|把|将|这|当前的)*(关闭|关掉|删除|删掉)?(这)?[0-9]+个?(标签页?|选项卡)(都|全部|全)?(关掉|关闭|删除|删掉|关了)?吧?$|^close (the )?[0-9]+ tabs$"#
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
                  group.elementsEqual(first) { $0.label == $1.label && $0.rect == $1.rect && $0.state == $1.state }
              }) else { return nil }
        return first
    }
}
