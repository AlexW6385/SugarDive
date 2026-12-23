import Foundation
import Testing

@testable import Core

/// A model that answers what the test says.
@MainActor private final class Script: Mind {
    var answers: [String: String], asked = [String](), seen = 0, slow = 0.0
    init(_ answers: [String: String]) { self.answers = answers }
    func look(_ s: Scene) { seen += 1 }
    func think(_ s: Scene, _ words: String) async throws -> String {
        asked.append(words)
        if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        guard let a = answers[words] else { throw Problem.unavailable }
        return a
    }
}
@MainActor private func make(_ answers: [String: String], _ elements: [Element] = page) -> (
    Flow, FakeDesk, Script
) {
    let d = FakeDesk(world(elements))
    let f = Flow(d)
    let m = Script(answers)
    f.mind = m
    return (f, d, m)
}
extension Flow {
    @MainActor fileprivate func tell(_ q: String) async {
        submit(q, spoken: true)
        for _ in 0..<12 {
            let current = job
            await current?.value
            await Task.yield()
        }
    }
}
private func name(_ id: Int, _ list: [Element] = page) -> String {
    Scene(world(list)).targets.first { $0.element.id == id }!.name
}

@Test func sceneListsWhatCanBeNamed() {
    let s = Scene(world(focus: 4))
    #expect(s.text.contains("应用：Google Chrome"))
    #expect(s.text.contains("# 按钮\n") && s.text.contains("\n分享\n"))
    // Twins are told apart by where they are, switches by their state.
    #expect(s.text.contains("收藏（左上）") && s.text.contains("收藏（右上）") && s.text.contains("蓝牙（关着）"))
    #expect(s.text.contains("# 光标\n搜索"))
    #expect(s.text.contains("# 其他应用\nSafari、微信"))
    #expect(s.grammar.contains(#""收藏（左上）" | "收藏（右上）""#))
    #expect(
        Scene(world([Element(1, "AXButton", [#"a "b" \c"#], box(0, 0))])).grammar.contains(
            #""a \"b\" \\c""#))
}
@Test func oneThingIsListedOnce() {
    // The picture and the title of a video lead to the same page. Equal buttons in rows do not.
    let title = "三分钟看懂黑洞是怎么形成的"
    let s = Scene(
        world([
            Element(1, "AXLink", [title], box(10, 10, 200, 110)),
            Element(2, "AXLink", [title], box(10, 130, 200, 40)),
            Element(3, "AXStaticText", [title], box(12, 132, 180, 30), active: false),
            Element(4, "AXLink", ["1.5M 2589 11:59"], box(10, 180)),
            Element(5, "AXButton", ["Add to wishlist"], box(400, 10, 90, 24)),
            Element(6, "AXButton", ["Add to wishlist"], box(400, 50, 90, 24)),
            Element(7, "AXSlider", [], box(10, 500, 600)),
        ]))
    #expect(s.targets.map(\.element.id) == [1, 5, 6, 7])
    // The model does not have to write a long title to the end.
    #expect(s.targets[0].name == "三分钟看懂黑洞是" && s.text.contains(title))
    #expect(s.targets[3].name == "滑块")
}
@MainActor @Test func whatIsNotThereIsSaid() async {
    let (f, d, _) = make(["有没有小猫": "click ?小猫", "拖到一半": "slide ?进度条 → 50%"])
    for (q, what) in [("有没有小猫", "小猫"), ("拖到一半", "进度条")] {
        await f.tell(q)
        #expect(f.message == "没看到「\(what)」")
    }
    #expect(d.done.isEmpty)
}
@MainActor @Test func aNameOnScreenIsFoundAnyway() async {
    let (f, d, _) = make(["帮我把它分享出去": "click ?分享"])
    await f.tell("帮我把它分享出去")
    #expect(d.done == ["press 8"])
}
@MainActor @Test func aLittleIsNotAClick() async {
    let (f, d, m) = make(["快进一点": "key right"])
    d.world.pointer = Element(8999, "pointer", ["鼠标处"], box(5, 5))
    await f.tell("快进一点")
    #expect(m.asked == ["快进一点"] && f.message.hasPrefix("按 →"), "\(m.asked) \(d.done) \(f.message)")
}
@MainActor @Test func leavingFullScreen() async {
    // In full screen the buttons of the window are gone, and the menu may still offer the way in.
    #expect(
        short(
            Finder(
                {
                    var w = world([Element(1, "AXButton", ["全屏"], box(10, 10))])
                    w.snapshot.full = true
                    return w
                }()
            ).resolve("退出全屏")) == "press Enter Full Screen")
    for (full, step) in [(true, "press AXFullScreenButton"), (false, "key ⎋")] {
        let (f, d, _) = make([:], page + [Element(77, "AXFullScreenButton", [], box(2, 2))])
        d.world.snapshot.full = full
        await f.tell("退出全屏")
        #expect(d.done == [step])
    }
}
@Test func longScreensKeepWhatCanBePressed() {
    let texts = (0..<200).map { Element(100 + $0, "AXStaticText", ["段落 \($0)"], box(10, 10), active: false) }
    let s = Scene(world(texts + page), limit: 30)
    #expect(s.targets.count == 20)
    #expect(s.targets.contains { $0.element.id == 8 })
}
@Test func buttonsHaveRoomBesideManyLinks() {
    let links = (0..<200).map { Element(100 + $0, "AXLink", ["第 \($0) 篇文章的标题"], box(10, 10 + Double($0))) }
    let s = Scene(world(links + [Element(1, "AXButton", ["Show more"], box(400, 10))]), limit: 30)
    #expect(s.targets.count == 30 && s.targets.contains { $0.element.id == 1 })
}
@Test func textStandsForTheLinkAroundIt() {
    let w = world([
        Element(1, "AXLink", ["Yone Alice"], box(10, 10, 100)),
        Element(2, "AXStaticText", ["Alice"], box(40, 12, 60, 20), active: false, parent: 1),
    ])
    #expect(short(Finder(w).resolve("点一下Alice")) == "press 1")
    // One with just this name comes first.
    let exact = world(w.snapshot.elements + [Element(3, "AXLink", ["Alice"], box(300, 10))])
    #expect(short(Finder(exact).resolve("点一下Alice")) == "press 3")
}
@Test func passwordsAreNeverListed() {
    let s = Scene(world([Element(1, "AXSecureTextField", ["密码"], box(0, 0))]))
    #expect(!s.text.contains("密码"))
}
@MainActor @Test func plainCommandsNeverWaitForTheModel() async {
    let (f, d, m) = make([:])
    for q in ["打开 Safari", "下翻半页", "鼠标移到分享"] { await f.tell(q) }
    #expect(d.done == ["open Safari", "scroll 0 1 50", "hover 8"])
    #expect(m.asked.isEmpty)
}
@MainActor @Test func modelStepsUseTheSameChecks() async {
    let (f, d, _) = make([
        "这个不错存起来": "click \(name(6))", "那新开一个标签页呗": "key cmd+t",
        "看看下面还有啥": "scroll down", "帮我查查明天的天气": "search 明天天气",
        "切到那个写代码的": "open Visual Studio Code",
    ])
    await f.tell("这个不错存起来")
    #expect(d.done == ["press 6"])
    for q in ["那新开一个标签页呗", "看看下面还有啥", "切到那个写代码的"] { await f.tell(q) }
    #expect(d.done.dropFirst() == ["key ⌘T", "scroll 0 1 85", "open Visual Studio Code"])
    await f.tell("帮我查查明天的天气")
    #expect(d.done.last == "type 4 明天天气 ↩")
}
@MainActor @Test func modelCannotNameWhatIsNotThere() async {
    for bad in [
        "click 没有的", "key cmd+foo", "calc rm -rf",
        "sure!", "",
    ] {
        let (f, d, _) = make(["来点奇怪的": bad])
        await f.tell("来点奇怪的")
        #expect(d.done.isEmpty && f.phase == .idle, "\(bad)")
    }
}
@MainActor @Test func graveStepsOfTheModelAreAskedAbout() async {
    let list = [Element(1, "AXButton", ["Send"], box(10, 10))]
    let (f, d, _) = make(["发出去吧": "click Send"], list)
    await f.tell("发出去吧")
    #expect(d.done.isEmpty && f.message.contains("说「确定」"))
    await f.tell("确定")
    #expect(d.done == ["press 1"])
}
@MainActor @Test func theRestComesAfterTheFirstStep() async {
    let (f, d, m) = make([
        "到浏览器里瞅瞅有没有新消息": "open Safari\nthen 有没有新消息",
        "有没有新消息": "key cmd+r",
    ])
    await f.tell("到浏览器里瞅瞅有没有新消息")
    #expect(d.done == ["open Safari", "key ⌘R"])
    #expect(m.asked == ["到浏览器里瞅瞅有没有新消息", "有没有新消息"])
}
@MainActor @Test func talkingToSomebodyElseChangesNothing() async {
    let (f, d, _) = make(["妈你先吃吧": "none"], page + [Element(99, "AXButton", ["删除"], box(500, 700))])
    await f.tell("点删除")
    await f.tell("妈你先吃吧")
    try? await Task.sleep(nanoseconds: 50_000_000)
    #expect(f.phase == .preview && d.done.isEmpty)
    await f.tell("确定")
    #expect(d.done == ["press 99"])
}
@MainActor @Test func answersAreShownAndNothingIsDone() async {
    let (f, d, _) = make([
        "你会干嘛": "say 我来操作电脑", "算算这个": "calc 128*46",
    ])
    await f.tell("你会干嘛")
    #expect(f.message == "我来操作电脑")
    await f.tell("算算这个")
    #expect(f.message == "128*46 = 5888" && d.done.isEmpty)
}
@MainActor @Test func calculatorsGetTheKeys() async {
    let digits = (0...9).map { Element(100 + $0, "AXButton", ["\($0)"], box(Double($0) * 90, 10)) }
    let (f, d, _) = make(["算一下35加76": "calc 35+76"], digits)
    await f.tell("算一下35加76")
    #expect(d.done == ["type 0 35+76 ↩"])
}
@MainActor @Test func withoutTheModelThePlainWaysGoOn() async {
    let (f, d, m) = make([:])
    m.answers = [:]
    await f.tell("点分想")
    #expect(d.done == ["press 8 ?"])
}
/// The model starts while the person is still speaking, and its answer is used when the words stay the same.
@MainActor @Test func thinkingStartsBeforeThePhraseEnds() async {
    let (f, d, m) = make(["那个再来一页空白的": "key cmd+t"])
    f.warm()
    try? await Task.sleep(nanoseconds: 30_000_000)
    let t = now()
    f.voice(at: t)
    f.hearing(["那个再来一页空白的"], settled: true, at: t)
    f.tick(t + 0.15)
    try? await Task.sleep(nanoseconds: 30_000_000)
    #expect(m.asked == ["那个再来一页空白的"])
    f.tick(t + 0.45)
    for _ in 0..<5 { await f.job?.value }
    #expect(d.done == ["key ⌘T"])
    #expect(m.asked.count == 1)
}
@Test func sumsInWords() {
    for (q, a) in [
        ("算一下35除以35", "35/35"), ("128乘以46等于多少", "128*46"), ("帮我算算3加4减5是几", "3+4-5"), ("12乘12", "12*12"),
    ] {
        #expect(Sum.said(q) == a, "\(q)")
    }
    for q in ["加一个收藏", "35", "点3加速", "把第3个加入购物车", "输入3加4", "减小音量"] { #expect(Sum.said(q) == nil, "\(q)") }
}
@Test func wordsWithoutAFieldGoIntoThePageAndNotIntoTheAddress() {
    let bar = Element(1, "AXTextField", ["Address and search bar"], box(100, 10, 400))
    let own = Element(2, "AXTextField", ["Search"], box(100, 80, 400))
    let finder = Finder(world([bar, own]))
    #expect(short(finder.resolve("搜一下周杰伦")) == "type 2 周杰伦 ↩")
    #expect(short(finder.resolve("输入周杰伦")) == "type 2 周杰伦")
    #expect(short(Finder(world([bar])).resolve("搜一下周杰伦")) == "type 1 周杰伦 ↩")
    // The only field of a page is the one to search in, even without a name.
    let plain = Element(3, "AXTextField", [], box(100, 80, 400))
    #expect(short(Finder(world([bar, plain])).resolve("搜一下周杰伦")) == "type 3 周杰伦 ↩")
}
@Test func onlySlidersSlideAndLoneLettersAreNoKeys() {
    let g = Scene(
        world([Element(1, "AXButton", ["Play"], box(0, 0)), Element(2, "AXSlider", ["Volume"], box(0, 50))])
    ).grammar
    #expect(g.contains(#"bar ::= "Volume" | other"#) && g.contains(#"name ::= "Play" | "Volume" | other"#))
    #expect(g.contains(#"key ::= "return" | "space""#))
    // A name never ends in a space, which the model would not write.
    let s = Scene(world([Element(1, "AXTextField", ["Address and search bar"], box(0, 0))]))
    #expect(s.targets[0].name == "Address and")
}
@Test func arithmetic() {
    for (q, a) in [
        ("35+76", "111"), ("35/35", "1"), ("128*46", "5888"), ("(1+2)×3", "9"), ("10/4", "2.5"),
        ("50%*8", "4"), ("0.1+0.2", "0.3"),
    ] {
        #expect(Sum.of(q)?.value == a, "\(q)")
    }
    for q in ["", "a+b", "1/0", "3+", "os.exit"] { #expect(Sum.of(q) == nil, "\(q)") }
}
@MainActor @Test func stoppingWithNothingToStopIsAboutTheScreen() async {
    let (f, d, _) = make(["停一下": "key pause", "瞅瞅有没有新的": "open Safari\nthen 瞅瞅有没有新的"])
    var slept = 0
    f.sleep = { slept += 1 }
    await f.tell("停一下")
    #expect(slept == 0 && d.done == ["key 暂停"])
    // The same words again, because they are now said to another app.
    await f.tell("瞅瞅有没有新的")
    #expect(d.done.prefix(2) == ["key 暂停", "open Safari"])
    await f.tell("停止")
    #expect(slept == 1)
}
@Test func shortcutsAsPeopleWriteThem() {
    #expect(Chord(written: "cmd+t") == Chord("t", .command))
    #expect(Chord(written: "Shift+Cmd+N") == Chord("n", [.command, .shift]))
    #expect(Chord(written: "enter") == Chord("return"))
    #expect(Chord(written: "volumeup") == Chord("volumeup"))
    #expect(Chord(written: "cmd+") == nil && Chord(written: "banana") == nil)
}
@Test func addressesAndSliders() {
    for (t, u) in [
        ("bilibili.com", "https://bilibili.com"), ("https://github.com/x", "https://github.com/x"),
        ("www.a.cn/b?c=1", "https://www.a.cn/b?c=1"),
    ] {
        #expect(Plan.address(t)?.absoluteString == u, "\(t)")
    }
    for t in ["天气", "sky dive", "bilibili", "3.5", "file:///etc", "javascript:alert(1)", "a:b@c.com"] {
        #expect(Plan.address(t) == nil, "\(t)")
    }
    #expect(Chord.share("50%", of: 0) == 0.5)
    #expect(Chord.share("1:30", of: 180) == 0.5)
    #expect(
        Chord.share("5:00", of: 180) == nil && Chord.share("half", of: 9) == nil
            && Chord.share("120%", of: 9) == nil)
}
@MainActor @Test func theModelKnowsAddressesAndPlacesInAVideo() async {
    let bar = Element(1, "AXSlider", ["进度"], box(10, 500, 600))
    let (f, d, _) = make(
        [
            "打开哔哩哔哩": "go bilibili.com", "拖到一半": "slide 进度 → 50%",
            "到三分二十": "slide 进度 → 3:20",
        ], [bar])
    for q in ["打开哔哩哔哩", "拖到一半", "到三分二十"] { await f.tell(q) }
    #expect(d.done == ["web bilibili.com", "slide 1 50%", "slide 1 3:20"])
}
@Test func stepsAsTheModelWritesThem() throws {
    let s = try Step("drag a → b → c\nthen 打开它")
    #expect(s.action == "drag" && s.text == "a → b" && s.to == "c" && s.rest == "打开它")
    for bad in ["", "click", "none of it", "delete everything", "slide 进度"] {
        #expect(throws: Problem.invalid) { try Step(bad) }
    }
}
