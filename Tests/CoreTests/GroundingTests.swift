import Foundation
import Testing

@testable import Core

private func button(
    _ id: Int, _ label: String, _ x: Double, _ y: Double, _ verbs: [Op] = [.press, .click],
    enabled: Bool = true
) -> Element {
    Element(id, "AXButton", label, CGRect(x: x, y: y, width: 80, height: 30), verbs, enabled: enabled)
}
private func act(_ q: String, _ elements: [Element], focus: Int? = nil) -> Action {
    Local.decide(q, Snapshot(1, elements, focus: focus))
}

@Test func longestLabelWins() {
    let es = [button(1, "收藏", 10, 10), button(2, "收藏夹", 200, 10)]
    #expect(act("点收藏夹", es) == Action(.press, 2))
    #expect(act("点收藏", es) == Action(.press, 1))
    #expect(act("open settings", [button(1, "Set", 10, 10), button(2, "Settings", 200, 10)]) == Action(.press, 2))
    #expect(act("点 star", [button(1, "a", 10, 10), button(2, "Star", 200, 10)]) == Action(.press, 2))
}
@Test func labelWordsAreNotCommands() {
    // Direction, negation and verb words inside a label describe the target, not the action.
    #expect(act("点下载", [button(1, "下载", 10, 10), button(2, "下载", 10, 300)]).op == .ask)
    #expect(act("点一下收藏", [button(1, "收藏", 10, 10), button(2, "收藏", 10, 300)]).op == .ask)
    #expect(act("点类别", [button(1, "类别", 10, 10)]) == Action(.press, 1))
    #expect(act("点取消", [button(1, "取消", 10, 10)]) == Action(.press, 1))
    #expect(act("点菜单", [button(1, "菜单", 10, 10)]) == Action(.press, 1))
}
@Test func negationStillBlocks() {
    let es = [button(1, "收藏", 10, 10), button(2, "取消", 500, 10)]
    for q in ["取消", "别点取消", "不要点收藏", "点收藏算了", "点右边的收藏，取消", "等下点收藏", "停止"] {
        #expect(act(q, es).op == .ask, "\(q)")
    }
}
@Test func directionNeedsSeparation() {
    let stacked = [button(1, "收藏", 10, 10), button(2, "收藏", 11, 300)]
    #expect(act("点右边的收藏", stacked).op == .ask)
    #expect(act("点下面的收藏", stacked) == Action(.press, 2))
    let row = [button(1, "收藏", 10, 10), button(2, "收藏", 300, 11)]
    #expect(act("点右侧的收藏", row) == Action(.press, 2))
    #expect(act("点左上角的收藏", row) == Action(.press, 1))
    #expect(act("点上面的收藏", row).op == .ask)
    // Neither candidate is both further right and further up.
    #expect(act("点右上角的收藏", [button(1, "收藏", 10, 10), button(2, "收藏", 300, 300)]).op == .ask)
}
@Test func disabledTargetIsNotReplaced() {
    let es = [button(1, "收藏", 10, 10), button(2, "收藏", 300, 10, enabled: false)]
    #expect(act("点右边的收藏", es).op == .ask)
    #expect(act("点左边的收藏", es) == Action(.press, 1))
}
@Test func nestedDuplicateCollapses() {
    let text = Element(2, "AXStaticText", "收藏", CGRect(x: 20, y: 15, width: 40, height: 18), [.click], parent: 1)
    #expect(act("点收藏", [button(1, "收藏", 10, 10), text]) == Action(.press, 1))
}
@Test func ordinals() {
    let column = [button(3, "播放", 10, 200), button(1, "播放", 10, 10), button(2, "播放", 10, 100)]
    #expect(act("点第二个播放", column) == Action(.press, 2))
    #expect(act("点第3个播放", column) == Action(.press, 3))
    #expect(act("点第五个播放", column).op == .ask)
    #expect(act("点第二个播放", column + [button(4, "播放", 500, 60)]).op == .ask)
    var partial = Snapshot(1, column)
    partial.partial = true
    #expect(Local.decide("点第二个播放", partial).op == .ask)
}
@Test func dictationIsLiteral() {
    let field = Element(1, "AXTextField", "备注", CGRect(x: 10, y: 10, width: 200, height: 30), [.typeText])
    #expect(act(" 输入 别忘了取消订阅", [field], focus: 1) == Action(.typeText, 1, text: "别忘了取消订阅"))
    #expect(act("输入：Hello", [field], focus: 1) == Action(.typeText, 1, text: "Hello"))
    #expect(act("输入hello", [field]).op == .ask)
}
@Test func clarificationKeepsTheVerb() {
    let filler = (10..<60).map { button($0, "项\($0)", 10, Double($0) * 10) }
    let twins = [button(1, "收藏", 10, 700), button(2, "收藏", 300, 700)]
    let d = Local.resolve("点收藏", Snapshot(1, filler + twins))
    #expect(d.action.op == .ask && d.options == [Action(.press, 1), Action(.press, 2)])
    let panes = [1, 2].map {
        Element($0, "AXScrollArea", "", CGRect(x: $0 * 300, y: 0, width: 200, height: 400), [.scroll, .click])
    }
    let scroll = Local.resolve("下翻半页", Snapshot(1, panes))
    #expect(scroll.options == [Action(.scroll, 1, amount: -200), Action(.scroll, 2, amount: -200)])
}
@Test func everySeedKeepsTheOutcome() throws {
    for seed in 0..<300 {
        for i in 0..<60 {
            let scene = Scene(i, seed: seed)
            let a = Local.decide(scene.goal, scene.snapshot)
            try a.validate(scene.snapshot)
            #expect((a.op == .ask) == (40..<50).contains(i), "seed \(seed) scene \(i)")
        }
    }
}
@Test func spokenHomophones() {
    for (heard, meant) in [
        ("脸右边的收藏", "点右边的收藏"), ("连左边的收藏", "点左边的收藏"), ("一到右上角", "移到右上角"), ("下翻半夜", "下翻半页"),
        ("连接", "连接"), ("点脸书", "点脸书"), ("电影", "电影"), ("输入 脸上有笑", "输入 脸上有笑"), ("点半夜", "点半夜"),
    ] {
        #expect(Spoken.normalize(heard) == meant)
    }
}
@Test func chineseNamesForEnglishControls() {
    let keys = [button(1, "Add", 10, 10), button(2, "Equals", 100, 10), button(3, "Add to Memory", 200, 10)]
    #expect(act("点加号", keys) == Action(.press, 1))
    #expect(act("点等于号", keys) == Action(.press, 2))
    #expect(act("点 add to memory", keys) == Action(.press, 3))
    let dialog = [button(1, "Cancel", 10, 10), button(2, "Save", 100, 10)]
    #expect(act("点取消", dialog) == Action(.press, 1))
    #expect(act("点保存", dialog) == Action(.press, 2))
    for q in ["取消", "别点取消", "不要保存", "点保存，取消"] { #expect(act(q, dialog).op == .ask, "\(q)") }
    // Two controls that share a spoken name are a choice for the person.
    #expect(act("点返回", [button(1, "Back", 10, 10), button(2, "Go Back", 200, 10)]).op == .ask)
    #expect(act("打开", [button(1, "Open", 10, 10)]) == Action(.press, 1))
}
