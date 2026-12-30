import Foundation

/// One description drives the prompt, constrained decoding and the response parser.
/// Tool selection is independent of the inference backend and the macOS executor.
struct ToolSpec: Sendable {
    let name: String
    let usage: String
    let arguments: String
    let terminal: Bool

    init(_ name: String, _ usage: String, _ arguments: String = "text", terminal: Bool = false) {
        self.name = name
        self.usage = usage
        self.arguments = arguments
        self.terminal = terminal
    }

    var help: String { name + " " + usage }
    var rule: String { arguments.isEmpty ? "\"\(name)\"" : "\"\(name) \" " + arguments }

    static let page: [ToolSpec] = [
        .init("hover", "名称 移动鼠标", "name"),
        .init("click", "名称 点击或聚焦输入框", "name"),
        .init("double", "名称 双击打开文件", "name"),
        .init("right", "名称 右键", "name"),
        .init("drag", "起点 → 终点", #"name " → " name"#),
        .init("slide", "滑块 → 50% 或 1:30", #"bar " → " spot"#),
        .init("type", "原文 只打字"),
        .init("search", "关键词 搜索并提交"),
    ]
    static let system: [ToolSpec] = [
        .init("go", "网址"),
        .init("open", "应用名 打开应用"),
        .init("quit", "应用名 退出应用"),
        .init("hide", "应用名 隐藏应用"),
        .init("calc", "算式"),
        .init("key", "键名 可加 cmd+、ctrl+、option+、shift+ 和次数 x2", #"key (" x" [1-9] [0-9]?)?"#),
        .init("volume", "整数 仅指定百分比时设置系统音量（0到100）", #"([0-9] [0-9]? | "100")"#),
        .init("brightness", "整数 仅明确指定数值时设置屏幕亮度（0到100），禁止猜测数值。调亮一点用 key brightnessup，调暗一点用 key brightnessdown", #"([0-9] [0-9]? | "100")"#),
        .init("clipboard", "open 打开复制的网址", #""open""#),
        .init("scroll", "up/down/left/right/top/bottom，半页用 scroll down 50%", #"way (" " [1-9] [0-9]? "%")?"#),
    ]
    static let responses: [ToolSpec] = [
        .init("say", "回答或追问", terminal: true),
        .init("none", "无需操作", "", terminal: true)
    ]

    static let standard = system + page + responses
    static let names = Set(standard.map(\.name) + ["done", "ask"])
    static let replies = responses.map(\.rule).joined(separator: " | ")

    /// Multiple editable fields need an explicit destination in the model response.
    static func pageTools(fieldCount: Int) -> [ToolSpec] {
        guard fieldCount > 1 else { return page }
        let options = (1...fieldCount).map { "\"@\($0) \"" }.joined(separator: " | ")
        return page.map { tool in
            guard tool.name == "type" || tool.name == "search" else { return tool }
            return ToolSpec(tool.name, "@编号 " + tool.usage, "(\(options)) text")
        }
    }
}

extension Scene {
    /// Read-only adapter for the offline decision benchmark.
    public func decisionInput(_ words: String, apps: [String]) -> [String: Any] {
        var input: [String: Any] = [
            "actions": ToolSpec.standard.map(\.name), "words": words, "screen": text + extra,
            "history": historyForLog, "apps": apps, "targets": targets.map(\.name),
            "fields": inputFields.map(\.name), "digits": Transcript.digits(words),
        ]
        input["literal"] = Reader.literalKey(words)
        input["volume"] = Reader.volume(words)
        if case let .type(value, _, _)? = Reader.typing(words).first { input["type"] = value }
        if case let .search(value, _)? = Reader.search(words).first { input["search"] = value }
        return input
    }
}
