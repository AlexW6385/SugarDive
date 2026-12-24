/// The closed part of the language: how people say an operation, a position or a kind of control, plus
/// the words that carry no meaning here. Names of things never belong in this file. They come from the
/// screen, the menus, the installed apps and the translations those ship with.
public enum Side: Sendable, Hashable { case left, right, up, down, middle, beside }
public enum Verb: Sendable, Hashable {
    case press, open, launch, close, quit, hide, double, right, hover, focus
}

enum Tag: Hashable {
    /// Politeness comes before the verb. After it, 开始 or 现在 can only be a name.
    case filler, polite
    case verb(Verb)
    case side([Side])
    case nth(Int)
    case kind(Kind)
    case the, this
    case times(Int)
}

public enum Words {
    static let politeness = [
        "请", "请你", "麻烦", "麻烦你", "帮我", "帮忙", "帮我把", "给我", "我想", "我想要", "我要", "我需要", "能不能", "可不可以", "可以",
        "能", "你", "现在", "先", "再", "开始", "那就", "就", "嗯", "呃", "啊", "哦", "好", "来", "直接", "赶紧", "快", "然后",
        "接着", "please", "can you", "could you", "would you", "i want to", "i want", "lets", "just", "now",
        "hey", "ok",
    ]
    private static let glue = [
        "把", "将", "在", "对", "对着", "到", "用", "的", "一下", "叫", "叫做", "名叫", "名为", "写着", "标着", "名字是", "the",
        "a", "an", "on", "to", "my", "called", "named", "labeled",
    ]
    private static let endings = [
        "吧", "啊", "呀", "呢", "吗", "了", "哦", "啦", "嘛", "好吗", "好不好", "可以吗", "行吗", "谢谢", "一下", "一次", "下", "就行",
        "就好", "就可以", "就可以了", "即可", "的", "上", "里", "里面", "那里", "那儿", "这里", "please", "thanks", "thank you",
        "now", "for me",
    ]
    private static let one = ["那个", "那一个", "这一个", "一个", "个", "那", "那种", "that", "this", "that one", "one"]
    private static let this = [
        "这个", "这", "它", "此", "该", "当前", "当前的", "该内容", "此内容", "这些内容", "内容", "选中的", "已选中的", "选中的内容", "选中的东西",
        "所选内容", "所选", "选中的文字", "这些", "这段", "it", "this one", "the selection", "selected",
    ]
    static let verbs: [(Verb, [String])] = [
        (
            .press,
            [
                "点击", "点按", "轻点", "单击", "点开", "点下", "点", "按下", "按", "选择", "选取", "选中", "选", "进入", "进", "去",
                "看看", "看", "戳", "click on", "click", "tap on", "tap", "press", "push", "hit", "select",
                "choose", "pick", "go to",
            ]
        ),
        (
            .open,
            [
                "打开", "开启", "开", "启用", "勾选", "勾上", "显示", "查看", "open", "open up", "show", "turn on",
                "enable", "check",
            ]
        ),
        (
            .launch,
            [
                "启动", "运行", "切换到", "切换至", "切到", "切换", "跳到", "跳转到", "转到", "换到", "回到", "switch to", "launch",
                "start",
            ]
        ),
        (
            .close,
            [
                "关闭", "关掉", "关上", "关", "停用", "禁用", "取消勾选", "取消选中", "收起", "close", "turn off", "disable",
                "uncheck",
            ]
        ), (.quit, ["退出", "结束", "quit", "exit"]), (.hide, ["隐藏", "hide"]),
        (
            .double,
            [
                "双击", "连按", "连点", "连按两下", "连按两次", "连点两下", "点两下", "点两次", "点击两下", "点击两次", "点按两下", "点按两次",
                "轻点两下", "double click on", "double click", "doubleclick", "double tap",
            ]
        ),
        (
            .right,
            [
                "右键点击", "右键单击", "右键点按", "右键点一下", "右键点", "右键选择", "点右键", "点击右键", "按右键", "右击", "右键",
                "right click on", "right click", "rightclick", "secondary click",
            ]
        ), (.focus, ["聚焦到", "聚焦", "定位到", "激活", "focus on", "focus"]),
        (
            .hover,
            [
                "移动到", "移到", "移至", "悬停在", "悬停到", "悬停", "指向", "指到", "指着", "hover over", "hover on", "hover",
                "point to", "point at", "move to", "move the mouse to", "move mouse to",
            ]
                + ["鼠标", "鼠标指针", "指针", "光标"].flatMap { p in
                    ["移动到", "移到", "移至", "放到", "放在", "停在", "停到", "挪到", "指向", "指到", "悬停在", "悬停到"].map { p + $0 }
                }
        ),
    ]
    private static let kinds: [(Kind, [String])] = [
        (.button, ["按钮", "按键", "键", "钮", "button"]), (.link, ["链接", "超链接", "link"]),
        (
            .field,
            [
                "输入框", "文本框", "搜索框", "搜索栏", "地址栏", "编辑框", "对话框", "框", "栏", "field", "text field",
                "text box", "search box", "search field", "search bar", "box", "bar",
            ]
        ), (.toggle, ["复选框", "勾选框", "单选框", "开关", "选框", "checkbox", "check box", "toggle", "switch"]),
        (.tab, ["标签", "标签页", "选项卡", "页签", "tab"]),
        (.menu, ["菜单", "下拉菜单", "下拉框", "菜单项", "menu", "menu item"]),
        (.image, ["图标", "图片", "图", "图像", "icon", "image", "picture"]),
        (.row, ["条目", "列表项", "这一行", "那一行", "那行", "行", "文件夹", "文件", "row", "item", "folder", "file"]),
        (.slider, ["滑块", "slider"]), (.app, ["应用", "应用程序", "软件", "程序", "浏览器", "app", "application"]),
        (.text, ["文字", "文本", "字", "text"]), (.other, ["选项", "地方", "位置", "东西", "option"]),
    ]
    static let sides: [(String, [Side])] = {
        var out = [(String, [Side])]()
        let plain: [(String, Side)] = [("左", .left), ("右", .right), ("上", .up), ("下", .down)]
        for (c, s) in plain {
            for lead in ["", "最", "靠", "偏"] {
                for tail in ["边", "侧", "面", "方", "部", "端", "手边", "半边"] { out.append((lead + c + tail, [s])) }
            }
            out.append(("最" + c, [s]))
            for tail in ["数", "起", "往" + (c == "左" ? "右" : "左") + "数"] {
                for mid in ["", "边", "面"] { out += [("从" + c + mid + tail, [s]), (c + mid + tail, [s])] }
            }
        }
        for (h, x) in plain.prefix(2) {
            for (v, y) in plain.suffix(2) {
                for tail in ["", "角", "方", "边", "侧", "角落"] { out.append((h + v + tail, [x, y])) }
            }
        }
        for (words, s) in [
            ("顶部 顶上 顶端 最顶上 最顶部 top upper at the top on top above", Side.up),
            ("底部 底下 底端 最底下 最底部 bottom lower at the bottom below", .down),
            ("中间 正中间 最中间 中央 正中 当中 middle center in the middle", .middle),
            ("旁边 边上 隔壁 附近 旁 next to beside", .beside), ("left on the left leftmost", .left),
            ("right on the right rightmost", .right),
        ] {
            out += group(words).map { ($0, [s]) }
        }
        for (v, y) in [("top", Side.up), ("upper", .up), ("bottom", .down), ("lower", .down)] {
            for (h, x) in [("left", Side.left), ("right", .right)] {
                out += [("\(v) \(h)", [x, y]), ("\(v) \(h) corner", [x, y])]
            }
        }
        return out
    }()
    /// Splits a list written in one line. English entries of several words start with a known opener.
    private static func group(_ text: String) -> [String] {
        var out = [String]()
        var phrase = ""
        for w in text.split(separator: " ").map(String.init) {
            if ["at", "on", "in", "next"].contains(w) {
                phrase = w
            } else if !phrase.isEmpty {
                phrase += " " + w
                if w != "the" {
                    out.append(phrase)
                    phrase = ""
                }
            } else {
                out.append(w)
            }
        }
        return out
    }
    static let classifiers = Set("个项条行张首封页排列篇部集款份家位段格栏只件种")

    struct Token { let text: [Character], tag: Tag }
    /// Grouped by first character for the left end and by last character for the right end.
    static let left: [Character: [Token]] = Dictionary(
        grouping: tokens(politeness, .polite) + tokens(glue, .filler) + common
    ) { $0.text.first! }
    static let right: [Character: [Token]] = Dictionary(grouping: tokens(endings, .filler) + common) {
        $0.text.last!
    }
    private static let common: [Token] =
        tokens(one, .the) + tokens(this, .this) + verbs.flatMap { tokens($0.1, .verb($0.0)) }
        + kinds.flatMap { tokens($0.1, .kind($0.0)) }
        + sides.map { Token(text: Array($0.0), tag: .side($0.1)) }
    private static func tokens(_ list: [String], _ tag: Tag) -> [Token] {
        list.map { Token(text: Array($0), tag: tag) }
    }
    /// The most common ways to begin, to point and to ask for something that needs no name. Speech
    /// recognition is told to expect them, and phrases that make no sense are compared with them by sound.
    static let openers = ["点", "点击", "点一下", "打开", "关闭", "关掉", "双击", "右键点击", "右键", "切换到", "启动", "退出"]
    /// Only apps are switched to, started and quit.
    static let launchers = ["切换到", "启动", "退出"]
    static let pointers = ["左边的", "右边的", "上面的", "下面的", "中间的", "第一个", "第二个", "第三个", "第四个", "第五个", "最后一个"]
    static let whole = [
        "往下滚", "往上滚", "向下滚动", "向上滚动", "往下翻", "往上翻", "往下滚一点", "往上滚一点", "下翻半页", "上翻半页", "往下翻半页", "往上翻半页",
        "下一页", "上一页", "回到顶部", "滚到顶部", "滚到底部", "滚到最上面", "滚到最下面", "向左滚动", "向右滚动", "按回车", "按空格", "按退格",
        "显示编号",
    ]
    public static let spoken: [String] =
        openers + pointers.prefix(7) + ["输入", "搜索", "移到", "拖到", "确定", "取消", "停止"]
        + ["下翻半页", "上翻半页", "往下滚", "往上滚", "回到顶部", "滚到最下面", "全选", "复制", "粘贴", "撤销", "按回车", "显示编号", "网格", "切回去"]
}

/// Commands that macOS itself defines the same way for every app. The front app's own menu decides
/// whether one exists and what it is called there.
public struct Command: Sendable, Equatable {
    public enum Part: Sendable { case close, minimize, zoom, fullScreen, wayBack, hide, quit, recent }
    public let names: [String], chord: Chord
    /// The shortcut means the same in every app. Otherwise the menu title has to agree as well.
    public let fixed: Bool
    /// Works even when no app menu lists it.
    public let system: Bool
    /// The window button that does it, or the app it is about.
    public let part: Part?
    init(
        _ names: String, _ key: String, _ mods: Chord.Mods, fixed: Bool = true, system: Bool = false,
        part: Part? = nil
    ) {
        self.names = names.components(separatedBy: "|")
        chord = Chord(key, mods)
        self.fixed = fixed
        self.system = system
        self.part = part
    }
    public static let all: [Command] = [
        Command("复制|拷贝|copy", "c", .command), Command("粘贴|贴上|贴到这里|paste", "v", .command),
        Command("剪切|剪掉|cut", "x", .command), Command("撤销|撤消|撤回|undo", "z", .command),
        Command("重做|redo", "z", [.command, .shift]),
        Command("全选|全部选中|选中全部|选择全部|select all", "a", .command),
        Command("保存|存储|存盘|保存文件|保存文档|保存文稿|存储文件|存储文档|存储文稿|存一下|save", "s", .command),
        Command("另存为|存储为|save as", "s", [.command, .shift], fixed: false),
        Command("查找|页内查找|find", "f", .command), Command("查找下一个|find next", "g", .command),
        Command("打印|print", "p", .command),
        Command("新建|新建文件|新建文档|新建文稿|新建项目|创建新项目|new", "n", .command),
        Command("新建窗口|新窗口|开新窗口|打开新窗口|开个新窗口|new window", "n", .command),
        Command(
            "新建标签页|新标签页|新建标签|新标签|开新标签页|打开新标签页|开个新标签页|开个新标签|开标签页|打开标签页|新建一个标签页|打开一个新标签页|new tab", "t", .command
        ),
        Command(
            "恢复标签页|重新打开标签页|恢复刚关闭的标签页|重新打开关闭的标签页|reopen closed tab", "t", [.command, .shift], fixed: false),
        Command("关闭标签页|关闭标签|关掉标签页|关闭网页|关掉网页|关闭页面|关掉页面|关闭选项卡|close tab|close", "w", .command),
        Command(
            "关闭窗口|关掉窗口|关窗口|叉|那个叉|红叉|叉号|叉叉|关闭的叉|左上角的叉|关闭按钮|close window", "w", [.command, .shift],
            fixed: false, part: .close),
        Command("打开文件|打开文档|打开文稿|open file|open", "o", .command),
        Command("下一个标签页|下一个标签|后一个标签页|切换标签页|切换标签|next tab", "tab", .control, system: true),
        Command("上一个标签页|上一个标签|前一个标签页|previous tab", "tab", [.control, .shift], system: true),
        Command("最小化|最小化窗口|窗口最小化|minimize|minimize window", "m", .command, part: .minimize),
        Command(
            "最大化|最大化窗口|窗口最大化|放大窗口|窗口放大|填充|填满屏幕|maximize|fill|缩放|缩放窗口|zoom|zoom window", "", [],
            fixed: false, part: .zoom),
        Command(
            "全屏|进入全屏|全屏显示|窗口全屏|进入全屏幕|full screen|fullscreen|enter full screen", "f",
            [.command, .control], fixed: false, part: .fullScreen),
        Command(
            "退出全屏|退出全屏幕|取消全屏|关闭全屏|exit full screen|leave full screen", "f", [.command, .control],
            fixed: false,
            part: .wayBack),
        Command("隐藏应用|隐藏应用程序|隐藏窗口|隐藏app|hide app", "h", .command, part: .hide),
        Command(
            "退出应用|退出应用程序|退出程序|退出软件|退出app|关闭应用|关闭应用程序|关闭app|quit app", "q", .command, part: .quit),
        Command(
            "上一个应用|下一个应用|上一个应用程序|下一个应用程序|上一个app|下一个app|切换应用|切换app|切回去|回到刚才的应用|切回刚才的应用|previous app|next app",
            "tab", .command, system: true, part: .recent),
        Command("设置|偏好设置|打开设置|settings|preferences", ",", .command),
        Command("放大|放大页面|zoom in", "=", .command), Command("缩小|缩小页面|zoom out", "-", .command),
        Command("实际大小|原始大小|恢复大小|actual size|reset zoom", "0", .command, fixed: false),
        Command(
            "刷新|刷新页面|刷新网页|重新加载|重新加载页面|重新加载网页|重新载入|重新载入页面|reload|refresh|reload page|reload this page", "r",
            .command, fixed: false),
        Command(
            "返回|后退|返回上一页|回到上一页|回上一页|退回上一页|后退一页|go back|back|回到刚才的页面|回到刚才的那个页面|回到刚才那个页面|回到刚才那个文件夹|回到刚才的文件夹|回到之前的页面",
            "[",
            .command, fixed: false),
        Command("前进|前往下一页|前进一页|go forward|forward", "]", .command, fixed: false),
        Command("切换窗口|下一个窗口|上一个窗口|next window|cycle through windows", "`", .command, system: true),
        Command("删除|删掉|删了|delete", "delete", [], system: true),
        Command("关闭菜单|收起菜单|退出菜单|关闭弹出式菜单", "escape", [], system: true),
        Command(
            "截图|截屏|屏幕截图|拍摄屏幕快照|拍摄一张屏幕快照|截个图|screenshot|take a screenshot", "3", [.command, .shift],
            system: true),
        Command("锁屏|锁定屏幕|锁定|lock screen|lock the screen", "q", [.command, .control], system: true),
        Command("聚焦搜索|打开聚焦|显示聚焦|spotlight|open spotlight", "space", .command, system: true),
        Command("调度中心|显示所有窗口|mission control", "up", .control, system: true),
        Command("下一个桌面|右边的桌面|下一个空间|next desktop", "right", .control, system: true),
        Command("上一个桌面|左边的桌面|上一个空间|previous desktop", "left", .control, system: true),
        Command(
            "调高音量|音量调高|调大音量|音量调大|声音调大|声音调高|增大音量|音量加|声音大一点|音量大一点|大声一点|大声点|声音大点|volume up", "volumeup", [],
            system: true),
        Command(
            "调低音量|音量调低|调小音量|音量调小|声音调小|声音调低|减小音量|音量减|声音小一点|音量小一点|小声一点|小声点|声音小点|volume down", "volumedown", [],
            system: true),
        Command("静音|关闭声音|关掉声音|关声音|声音关掉|声音关闭|静音模式|打开静音模式|启用静音模式|mute", "mute", [], system: true),
        Command("取消静音|打开声音|声音打开|恢复声音|关闭静音模式|关闭静音|unmute", "unmute", [], system: true),
        Command("播放|播放音乐|继续播放|开始播放|放歌|play|play music", "play", [], system: true),
        Command("暂停|暂停播放|暂停音乐|停止播放|pause|pause music", "pause", [], system: true),
        Command("下一首|下一曲|下一首歌|下一首歌曲|切歌|换一首|换首歌|next song|next track", "next", [], system: true),
        Command("上一首|上一曲|上一首歌|上一首歌曲|previous song|previous track", "previous", [], system: true),
        Command(
            "调高亮度|亮度调高|调亮屏幕|屏幕调亮|屏幕亮一点|亮一点|增加亮度|亮度加|brightness up", "brighter", [], system: true),
        Command(
            "调低亮度|亮度调低|调暗屏幕|屏幕调暗|屏幕暗一点|暗一点|降低亮度|亮度减|brightness down", "darker", [], system: true),
        Command("显示桌面|回到桌面|隐藏桌面|看桌面|show desktop", "f11", [], system: true),
        Command("显示应用窗口|显示应用程序窗口|显示app窗口|show app windows", "down", .control, system: true),
    ]
    static let named: [String: [Command]] = Dictionary(
        grouping: all.flatMap { c in c.names.map { (Core.key($0), c) } }
    ) { $0.0 }.mapValues { $0.map(\.1) }
}
