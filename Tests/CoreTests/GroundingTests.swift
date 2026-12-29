import Foundation
import Testing

@testable import Core

private func button(_ id: Int, _ label: String, _ x: Double, _ y: Double, enabled: Bool = true) -> Element {
    Element(id, "AXButton", [label], box(x, y), enabled: enabled)
}
private func q(_ s: String, _ e: [Element], partial: Bool = false) -> String {
    ask(s, world(e, partial: partial, menus: false))
}

@Test func longestLabelWins() {
    let es = [button(1, "收藏", 10, 10), button(2, "收藏夹", 200, 10)]
    #expect(q("点收藏夹", es) == "press 2")
    #expect(q("点收藏", es) == "press 1")
    #expect(q("open settings", [button(1, "Set", 10, 10), button(2, "Settings", 200, 10)]) == "press 2")
    #expect(q("点 star", [button(1, "a", 10, 10), button(2, "Star", 200, 10)]) == "press 2")
    #expect(q("点击剑", [button(1, "击剑", 10, 10)]) == "press 1")
}
@Test func labelWordsAreNotCommands() {
    // Direction, negation and verb words inside a label describe the target, not the action.
    for (say, label) in [
        ("点下载", "下载"), ("点类别", "类别"), ("点取消", "取消"), ("点菜单", "菜单"), ("点右边栏", "右边栏"), ("点不保存", "不保存"),
        ("点第二页", "第二页"), ("点打开方式", "打开方式"), ("输入法设置", "输入法设置"), ("点搜索结果", "搜索结果"), ("点最后修改时间", "最后修改时间"),
    ] {
        #expect(q(say, [button(1, label, 10, 10), button(2, "其他", 10, 90)]) == "press 1", "\(say)")
    }
    let twins = [button(1, "下载", 10, 10), button(2, "下载", 10, 300)]
    #expect(q("点下载", twins) == "choose press 1 | press 2")
}
@Test func directionNeedsSeparation() {
    let stacked = [button(1, "收藏", 10, 10), button(2, "收藏", 11, 300)]
    #expect(q("点右边的收藏", stacked).hasPrefix("choose"))
    #expect(q("点下面的收藏", stacked) == "press 2")
    let row = [button(1, "收藏", 10, 10), button(2, "收藏", 300, 11)]
    #expect(q("点右侧的收藏", row) == "press 2")
    #expect(q("点左上角的收藏", row) == "press 1")
    #expect(q("点上面的收藏", row).hasPrefix("choose"))
    // Neither candidate is both further right and further up.
    #expect(q("点右上角的收藏", [button(1, "收藏", 10, 10), button(2, "收藏", 300, 300)]).hasPrefix("choose"))
    // A part of the window that was not read could hold the real one.
    #expect(q("点右侧的收藏", row, partial: true).hasPrefix("choose"))
}
@Test func disabledTargetIsNotReplaced() {
    let es = [button(1, "收藏", 10, 10), button(2, "收藏", 300, 10, enabled: false)]
    #expect(q("点右边的收藏", es) == "blocked 「收藏」 is unavailable")
    #expect(q("点左边的收藏", es) == "press 1")
    #expect(ask("点保存", world([button(1, "保存", 10, 10, enabled: false)])) == "blocked 「保存」 is unavailable")
}
@Test func nestedDuplicateCollapses() {
    let text = Element(2, "AXStaticText", ["收藏"], box(20, 15, 40, 18), active: false, parent: 1)
    #expect(q("点收藏", [button(1, "收藏", 10, 10), text]) == "press 1")
}
@Test func ordinals() {
    let column = [button(3, "播放", 10, 200), button(1, "播放", 10, 10), button(2, "播放", 10, 100)]
    #expect(q("点第二个播放", column) == "press 2")
    #expect(q("点第3个播放", column) == "press 3")
    #expect(q("点第五个播放", column).hasPrefix("choose"))
    #expect(q("点第二个播放", column + [button(4, "播放", 500, 60)]).hasPrefix("choose"))
    #expect(q("点第二个播放", column, partial: true).hasPrefix("choose"))
    // A grid is counted like text.
    let grid = [
        button(1, "播放", 10, 10), button(2, "播放", 200, 10), button(3, "播放", 10, 100),
        button(4, "播放", 200, 100),
    ]
    #expect(q("点第三个播放", grid) == "press 3")
    #expect(
        q("点右边第二个播放", [button(1, "播放", 10, 10), button(2, "播放", 200, 10), button(3, "播放", 400, 10)])
            == "press 2")
    #expect(q("点左边第一个播放", [button(1, "播放", 10, 10), button(2, "播放", 200, 10)]) == "press 1")
}
@Test func similarSoundsAreGuesses() {
    let es = [button(1, "隐私与安全性", 10, 10), button(2, "蓝牙", 10, 90), button(3, "音乐", 10, 160)]
    #expect(q("点兰牙", es) == "press 2 ?")
    #expect(q("点隐私", es) == "press 1 ?")
    #expect(q("点隐私和安全性", es) == "press 1 ?")
    #expect(q("点音", es) == "unknown 音")
    #expect(q("点红牙", es) == "unknown 红牙")
}
@Test func offAndOn() {
    let on = [Element(1, "AXCheckBox", ["蓝牙"], box(10, 10), state: "1"), button(2, "网络", 10, 90)]
    #expect(q("关闭蓝牙", on) == "press 1")
    #expect(q("打开蓝牙", on) == "say 「蓝牙」已经是打开的")
    #expect(q("关闭网络", on) == "blocked 「网络」 can’t be closed this way")
}
@Test func textIsTypedAsSaid() {
    let field = Element(1, "AXTextField", ["备注"], box(10, 10, 200))
    let w = world([field, Element(2, "AXSecureTextField", ["密码"], box(10, 90, 200))], focus: 1, menus: false)
    #expect(ask(" 输入 别忘了取消订阅", w) == "type 1 别忘了取消订阅")
    #expect(ask("输入：Hello, World!", w) == "type 1 Hello, World!")
    #expect(ask("输入点右边的收藏然后停止", w) == "type 1 点右边的收藏然后停止")
    #expect(ask("在密码里输入abc", w).hasPrefix("unknown"))
    #expect(
        ask("输入abc", world([Element(2, "AXSecureTextField", ["密码"], box(10, 90, 200))], focus: 2))
            == "blocked Enter the password yourself")
    #expect(ask("输入abc", world([button(1, "好", 10, 10)])) == "type 0 abc")
}
@Test func chineseForEnglishControls() {
    let keys = [button(1, "Add", 10, 10), button(2, "Equals", 100, 10), button(3, "7", 200, 10)]
    #expect(q("点加", keys) == "press 1")
    #expect(q("点等于", keys) == "press 2")
    #expect(q("点7", keys) == "press 3")
    #expect(q("按7", keys) == "press 3")
    // An exact name beats a translated one, and a window beats the menu.
    #expect(ask("点返回", world([button(1, "Back", 10, 10), button(2, "返回", 200, 10)])) == "press 2")
    #expect(ask("点保存", world([button(1, "Save", 10, 10)])) == "press 1")
}
@Test func commandsFollowTheMenuOfTheApp() {
    // 复制 is Duplicate in the system dictionary, but people mean ⌘C.
    #expect(ask("复制", world()) == "press Copy")
    // ⌘R means something else here, so 刷新 must not press it.
    let mail = [
        Element(
            10_000, "AXMenuItem", ["Reply"], place: .menu, chord: Chord("r", .command),
            path: ["Message", "Reply"]),
        Element(
            10_001, "AXMenuItem", ["Save"], enabled: false, place: .menu, chord: Chord("s", .command),
            path: ["File", "Save"]),
    ]
    let w = World(Snapshot(1, []), menu: Index(mail, names), names: names)
    #expect(ask("刷新", w) == "blocked This app doesn’t offer 「刷新」")
    #expect(ask("保存", w) == "blocked 「Save」 is unavailable")
    // Without a readable menu the standard shortcut remains.
    #expect(ask("粘贴", world(menus: false)) == "key ⌘V")
}
@Test func normalizedNames() {
    #expect(key("Wi‑Fi…") == "wifi")
    #expect(key("  Save As… ") == "save as")
    #expect(key("文件 (3)") == "文件3")
    #expect(key("ＡＢＣ　点") == "abc点")
    #expect(key("+") == "+")
    #expect(Sound.distance("移到", "一到") == 0)
    #expect(Sound.distance("点", "脸") == 0.25)
    #expect(Sound.distance("收藏", "分享") > 1.3)
    #expect(Sound.distance("第2个", "第二个") == 0)
    #expect(numeral("二十一个")?.value == 21)
    #expect(numeral("十二")?.value == 12)
}
@Test func aStretchedCheckboxIsClickedOnItsBox() {
    // Measured on macOS 26: a 200 pt wide checkbox responds up to about 50 pt from its left edge.
    let wide = Element(1, "AXCheckBox", ["蓝牙"], box(20, 100, 200, 30))
    #expect(wide.aim == CGPoint(x: 35, y: 115) && wide.center.x == 120)
    #expect(button(2, "分享", 20, 100).aim == button(2, "分享", 20, 100).center)
}
@Test func partsOfAPhraseAreJoined() {
    #expect(Transcript.join([["点"], ["右边的收藏", "右边的收场"]]) == ["点右边的收藏", "点右边的收场"])
    #expect(Transcript.join([["点", "脸"], ["sign in"]]) == ["点sign in", "脸sign in"])
    #expect(Transcript.join([["hello"], ["world"]]) == ["hello world"])
    #expect(Transcript.join([]) == [])
}
@Test func similarWordingIsAGuess() {
    let cart = [button(1, "添加到购物车", 10, 10), button(2, "删除", 10, 90), button(3, "保存", 10, 160)]
    #expect(q("点加入购物车", cart) == "press 1 ?")
    #expect(q("点删除账户", cart) == "unknown 删除账户")
    #expect(q("点保存为模板", cart) == "unknown 保存为模板")
}
