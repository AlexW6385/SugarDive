import Foundation

@testable import Core

func box(_ x: Double, _ y: Double, _ w: Double = 80, _ h: Double = 30) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

/// The part of a system dictionary that these tests need. The app reads the real one from macOS.
let dictionary: [String: [String]] = [
    "back": ["返回"], "forward": ["前进", "转发"], "reload this page": ["重新加载此页"], "new tab": ["新建标签页"],
    "new window": ["新建窗口"], "close tab": ["关闭标签页"], "save": ["保存"], "copy": ["拷贝"], "paste": ["粘贴"],
    "undo": ["撤销"],
    "redo": ["重做"], "select all": ["全选"], "find": ["查找"], "file": ["文件"], "edit": ["编辑"], "view": ["显示"],
    "print": ["打印"],
    "cut": ["剪切"], "settings": ["设置"], "add": ["加", "添加"], "equals": ["等于"], "cancel": ["取消"],
    "subtract": ["减"], "clear": ["清除"],
    "open": ["打开"], "search": ["搜索"], "delete": ["删除"], "close": ["关闭"], "add to cart": ["加入购物车"],
    "minimize": ["最小化"],
    "new folder": ["新建文件夹"], "duplicate": ["复制"], "zoom": ["缩放"], "fill": ["填充"],
]
let names = Names(shared: dictionary)

private func item(
    _ id: Int, _ menu: String, _ title: String, _ key: String = "", _ mods: Chord.Mods = .command,
    enabled: Bool = true
)
    -> Element
{
    Element(
        id, "AXMenuItem", [title], enabled: enabled, place: .menu,
        chord: key.isEmpty ? nil : Chord(key, mods), path: [menu, title])
}
let menu: [Element] =
    ["File", "Edit", "View"].enumerated().map {
        Element(10_000 + $0, "AXMenuBarItem", [$1], place: .menu, path: [$1])
    } + [
        item(10_010, "File", "New Tab", "t"), item(10_011, "File", "New Window", "n"),
        item(10_012, "File", "Close Tab", "w"),
        item(10_013, "File", "Save", "s"), item(10_014, "File", "Print…", "p"),
        item(10_015, "File", "New Folder", "n", [.command, .shift]),
        item(10_020, "Edit", "Undo", "z"), item(10_021, "Edit", "Redo", "z", [.command, .shift]),
        item(10_022, "Edit", "Cut", "x"),
        item(10_023, "Edit", "Copy", "c"), item(10_024, "Edit", "Paste", "v"),
        item(10_025, "Edit", "Select All", "a"),
        item(10_026, "Edit", "Find…", "f"), item(10_027, "Edit", "Duplicate", "d"),
        item(10_030, "View", "Reload This Page", "r"),
        item(10_031, "View", "Zoom In", "="), item(10_034, "View", "Zoom Out", "-"),
        item(10_035, "File", "Open…", "o"), item(10_032, "View", "Settings…", ","),
        item(10_033, "View", "Enter Full Screen", "f", [.command, .control]), item(10_036, "View", "Zoom"),
        item(10_037, "View", "Fill"),
    ]
let apps = [
    ("Safari", "running"), ("微信", ""), ("Google Chrome", "running"), ("系统设置", ""), ("备忘录", ""),
    ("Visual Studio Code", ""),
].enumerated().map {
    Element(
        50_000 + $0, "app", $1.0 == "系统设置" ? ["系统设置", "System Settings"] : [$1.0], state: $1.1, place: .app)
}

/// A browser-like window with twins, a list, a search field and rows to drag.
let page: [Element] = [
    Element(1, "AXButton", ["Back"], box(20, 10, 30)), Element(2, "AXButton", ["Forward"], box(60, 10, 30)),
    Element(3, "AXButton", ["Reload"], box(100, 10, 30)),
    Element(4, "AXTextField", ["搜索"], box(200, 10, 400)),
    Element(5, "AXButton", ["下载"], box(1000, 10)), Element(6, "AXButton", ["收藏"], box(40, 200)),
    Element(7, "AXButton", ["收藏"], box(900, 200)), Element(8, "AXButton", ["分享"], box(40, 300)),
    Element(9, "AXButton", ["评论"], box(40, 360)),
    Element(10, "AXScrollArea", [], box(0, 50, 1190, 740), active: false),
    Element(11, "AXRow", ["项目"], box(300, 420, 200), active: false, state: "selected"),
    Element(12, "AXRow", ["目标文件夹"], box(700, 420, 200), active: false),
    Element(13, "AXButton", ["播放"], box(300, 500)), Element(14, "AXButton", ["播放"], box(300, 560)),
    Element(15, "AXButton", ["播放"], box(300, 620)),
    Element(16, "AXCheckBox", ["蓝牙"], box(600, 600), state: "0"),
    Element(17, "AXCloseButton", [], box(4, 4, 12, 12)),
    Element(18, "AXMinimizeButton", [], box(20, 4, 12, 12)),
    Element(19, "AXFullScreenButton", [], box(36, 4, 12, 12)),
]
func world(_ elements: [Element] = page, focus: Int? = nil, partial: Bool = false, menus: Bool = true)
    -> World
{
    World(
        Snapshot(1, elements, focus: focus, partial: partial), menu: Index(menus ? menu : [], names),
        apps: Index(menus ? apps : [], names), names: names, front: menus ? apps[2] : nil,
        previous: menus ? apps[0] : nil,
        pointer: menus ? Element(1, "pointer", ["指针处"], box(500, 500, 2, 2)) : nil)
}

/// A short form that reads well in a table: press 8, type 4 你好 ↩, scroll 0 1 50, key ⌘C.
func short(_ p: Plan) -> String {
    let a = p.action
    var out: String
    switch a.op {
    case .scroll: out = "scroll \(a.scroll!.x) \(a.scroll!.y) \(a.scroll!.percent)"
    case .key: out = "key \(a.chord!.symbol)"
    case .type: out = "type \(p.target?.id ?? 0) \(a.text!)\(a.submit ? " ↩" : "")"
    case .brightness: out = "brightness " + a.text!
    case .volume: out = "volume " + a.text!
    case .web: out = "web \(a.text!)"
    case .slide: out = "slide \(p.target!.id) \(a.text!)"
    case .drag: out = "drag \(p.target!.id) \(p.to!.id)"
    default:
        let e = p.target!
        out =
            "\(a.op.rawValue) \(e.place == .window ? (e.role.hasSuffix("Button") && e.label.isEmpty ? e.role : String(e.id)) : e.label)"
    }
    return out + (a.times > 1 ? " ×\(a.times)" : "") + (p.sure ? "" : " ?")
}
func short(_ o: Outcome) -> String {
    switch o {
    case .act(let p): return short(p)
    case .choose(let list): return "choose " + list.map { short($0) }.joined(separator: " | ")
    case .blocked(let why): return "blocked \(why)"
    case .say(let text): return "say \(text)"
    case .unknown(let m): return "unknown \(m.name)"
    }
}
func ask(_ q: String, _ w: World) -> String { short(Finder(w).resolve(q)) }
