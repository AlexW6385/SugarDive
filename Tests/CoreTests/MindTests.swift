import Foundation
import Testing

@testable import Core

/// A model that answers what the test says.
@MainActor private final class Script: Mind {
    var answers: [String: String], asked = [String](), scenes = [Scene](), seen = 0, slow = 0.0
    init(_ answers: [String: String]) { self.answers = answers }
    func look(_ s: Scene) { seen += 1 }
    func think(_ s: Scene, _ words: String) async throws -> String {
        asked.append(words)
        scenes.append(s)
        if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        let step = ([words] + s.progress).joined(separator: "|")
        guard let a = answers[step] ?? answers[words]
        else { throw Problem.unavailable }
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
    #expect(s.text.contains("# 按钮\n") && s.text.contains("\n分享 [左边]\n"))
    // Twins are told apart by where they are, switches by their state.
    #expect(s.text.contains("收藏（左上）") && s.text.contains("收藏（右上）") && s.text.contains("蓝牙（关着） [下边]"))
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
    // The grammar accepts the same name shown in the prompt.
    #expect(s.targets[0].name == title && s.text.contains(title))
    #expect(s.targets[3].name == "滑块")
}
@MainActor @Test func whatIsNotThereIsSaid() async {
    let (f, d, _) = make(["有没有小猫": "click ?小猫", "拖到一半": "slide ?进度条 → 50%"])
    for (q, what) in [("有没有小猫", "小猫"), ("拖到一半", "进度条")] {
        await f.tell(q)
        #expect(f.message == "Couldn’t find 「\(what)」")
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
    #expect(m.asked == ["快进一点"] && f.message.hasPrefix("Press →"), "\(m.asked) \(d.done) \(f.message)")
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
        let (f, d, _) = make(["退出全屏": full ? "click 全屏" : "key escape"])
        d.world.snapshot.full = full
        await f.tell("退出全屏")
        #expect(d.done == [step])
    }
}
@Test func longScreensKeepWhatCanBePressed() {
    let texts = (0..<200).map { Element(100 + $0, "AXStaticText", ["段落 \($0)"], box(10, 10), active: false) }
    let s = Scene(world(texts + page), limit: 30)
    #expect(s.targets.count == 23)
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
@Test func theWindowHasButtonsAsWell() {
    let s = Scene(world())
    #expect(s.text.contains("# 窗口\n关闭窗口\n最小化窗口\n全屏"))
    for q in ["点一下叉", "点一下那个叉", "关闭窗口"] {
        #expect(short(Finder(world()).resolve(q)) == "press AXCloseButton", "\(q)")
    }
}
@MainActor @Test func theModelKnowsWhatWasJustDone() async {
    let (f, _, m) = make(["打开 Safari":"open Safari", "把刚才那个关掉": "click 分享"])
    for q in ["打开 Safari", "把刚才那个关掉"] { await f.tell(q) }
    #expect(m.asked.last == "把刚才那个关掉")
    #expect(m.scenes.last?.historyForLog.joined().contains("已执行 open Safari") == true)
}
@Test func aPieceOfATitleIsEnough() {
    let w = world([
        Element(1, "AXTab", ["黑洞 - Google 搜索 - Memory usage"], box(0, 0), state: "0"),
        Element(2, "AXTab", ["明天滑铁卢的天气 - Google 搜索"], box(100, 0), state: "1"),
        Element(3, "AXLink", ["飞天太子烧太庙，漏风木板挡大炮，明史迎来史诗级爆笑"], box(10, 100, 300)),
        Element(4, "AXLink", ["如果有一个月球那么大的小行星撞击地球，人类该怎么办？"], box(10, 200, 300)),
        Element(5, "AXButton", ["Back"], box(300, 0)),
    ])
    for (q, want) in [
        ("回到黑洞那个标签页", "press 1"), ("切到天气那个标签", "press 2"), ("打开那个明史迎来史诗级爆的视频", "press 3"),
        ("看看小行星撞击地球那个", "press 4"),
    ] { #expect(short(Finder(w).answer(q, guesses: false).0) == want, "\(q)") }
    // Too little, or not about opening it.
    for q in ["打开那个讲地球的视频", "把黑洞那个标签页关掉", "回到刚才那个标签页"] {
        #expect(short(Finder(w).answer(q, guesses: false).0).hasPrefix("unknown"), "\(q)")
    }
}
@MainActor @Test func aTabBehindIsShownBeforeItGoes() async {
    let tabs = [
        Element(50, "AXTab", ["黑洞 - 维基百科"], box(100, 0), state: "1"),
        Element(51, "AXTab", ["滑铁卢天气 - Google 搜索"], box(300, 0), state: "0"),
    ]
    let w = world(page + tabs)
    #expect(Finder(w).behind("把刚才查天气的那个标签页关掉")?.target?.id == 51)
    for q in ["把黑洞那个标签页关掉", "把那个标签页关掉", "回到天气那个标签页", "把天气关掉"] {
        #expect(Finder(w).behind(q) == nil, "\(q)")
    }
    let (f, d, _) = make(["把刚才查天气的那个标签页关掉": "click 滑铁卢天气 - Google 搜索\nmore", "把刚才查天气的那个标签页关掉|已执行 click 滑铁卢天气 - Google 搜索，画面变了": "key cmd+w"], page + tabs)
    await f.tell("把刚才查天气的那个标签页关掉")
    #expect(d.done.first == "press 51" && d.done.count == 2, "\(d.done)")
}
@Test func aPlayerHasOneButtonForBoth() {
    let w = world([
        Element(1, "AXButton", ["播放/暂停"], box(10, 700)), Element(2, "AXButton", ["弹幕"], box(90, 700)),
    ])
    for q in ["暂停", "先暂停一下", "播放"] { #expect(short(Finder(w).resolve(q)) == "press 1", "\(q)") }
    #expect(short(Finder(world([])).resolve("暂停")) == "key Pause")
}
@Test func theSidebarIsNotScrolledAfterAClickInIt() {
    let side = Element(1, "AXScrollArea", [], box(0, 0, 150, 440), active: false)
    let rows = Element(4, "AXOutline", [], box(0, 0, 150, 900), active: false, parent: 1)
    let row = Element(2, "AXRow", ["Applications"], box(10, 100), parent: 4)
    let list = Element(3, "AXScrollArea", [], box(150, 0, 770, 440), active: false)
    var w = world([side, rows, row, list])
    w.snapshot.focus = 2
    guard case .act(let p) = Finder(w).resolve("往下滑") else { return #expect(Bool(false)) }
    #expect(p.target?.id == 3)
}
@Test func filesInAListAreKnownAndOpenWithTwoClicks() {
    let bar = (0..<50).map { Element(100 + $0, "AXButton", ["Tool \($0)"], box(Double($0) * 20, 0, 18)) }
    let text = Element(1, "AXStaticText", ["538 items"], box(0, 700), active: false)
    let file = Element(2, "AXCell", ["Alex_Wang_Resume.pdf"], box(200, 100, 160), active: false)
    let w = world(bar + [text, file])
    #expect(Scene(w).targets.last?.name == "Alex_Wang_Resume.pdf" && Scene(w).text.contains("Alex_Wang_Resume.pdf"))
    for (verb, q, want) in [("double", "打开我的简历", "doubleClick 2"), ("click", "点一下我的简历", "press 2"), ("click", "打开我的简历", "press 2")] {
        #expect(short(try! #require(Finder(w).take(Step(verb + " Alex_Wang_Resume.pdf"), Scene(w)))) == want, "\(q)")
    }
}
@Test func dragRequiresTwoDistinctSceneTargets() {
    let w = world([
        Element(1, "AXButton", ["播放/暂停"], box(10, 10)), Element(2, "AXLink", ["热门活动"], box(10, 200)),
        Element(3, "AXImage", ["项目"], box(10, 400)),
    ])
    func drag(_ step: String) -> String {
        short(try! #require(Finder(w).take(Step(step), Scene(w))))
    }
    #expect(drag("drag 播放/暂停 → 热门活动") == "drag 1 2")
    #expect(drag("drag 项目 → 热门活动") == "drag 3 2")
    #expect(drag("drag 项目 → 项目").hasPrefix("blocked"))
    #expect(drag("drag 项目 → 不存在").hasPrefix("blocked"))
}
@Test func anotherTabIsANewOne() {
    let tab = Element(50, "AXTab", ["黑洞"], box(100, 0), state: "1")
    for q in ["再开一个标签", "开一个新标签", "打开一个标签页"] {
        #expect(short(Finder(world(page + [tab])).resolve(q)) != "press 50", "\(q)")
    }
}
@Test func whatIsScrolledAwayHasANameAsWell() {
    var w = world([Element(1, "AXButton", ["General"], box(10, 10))])
    var far = Element(2, "AXButton", ["Sound"], box(10, 2000))
    far.hidden = true
    w.snapshot.hidden = [far]
    #expect(Scene(w).targets.map(\.name) == ["General", "Sound"])
    #expect(short(Finder(w).resolve("点Sound")) == "press 2")
    #expect(short(try! #require(Finder(w).take(Step("click Sound"), Scene(w)))) == "press 2")
}
@MainActor @Test func aPlayerWithoutABarIsMovedByItsTimes() async {
    let times = [
        Element(50, "AXStaticText", ["00:20"], box(100, 700, 40), active: false),
        Element(51, "AXStaticText", ["04:00"], box(150, 700, 40), active: false),
    ]
    let (f, d, _) = make(
        ["拖到中间": "slide ?进度条 → 50%", "跳到五秒": "slide ?进度条 → 0:05", "往后60秒": "key right x12"], page + times)
    for q in ["拖到中间", "跳到五秒", "往后60秒"] { await f.tell(q) }
    #expect(d.done == ["key → ×20", "key ← ×3", "key → ×12"])
}
@Test func aSearchFieldIsNotSomethingToLookFor() {
    #expect(short(Finder(world()).resolve("在搜索框里搜索月光")) == "type 4 月光 ↩")
    #expect(Reader.search("在当前页面搜索框里搜索").isEmpty)
}
@Test func goingBackIsAPageOrAnApp() {
    for q in ["回去", "回到刚才的页面", "回到刚才的那个页面"] {
        #expect(short(Finder(world()).resolve(q)) == "press 1", "\(q)")
    }
}
@Test func thePointerMovesOnRequest() {
    for (q, x, y) in [("鼠标往右移一点", 581.0, 501.0), ("把鼠标向上移动", 501, 301)] {
        guard case .act(let p) = Finder(world()).resolve(q) else {
            Issue.record("\(q)")
            continue
        }
        #expect(p.action.op == .hover && p.target!.center == CGPoint(x: x, y: y), "\(q)")
    }
}
@Test func theOnlyFieldAtTheTopOfAPageIsForSearching() {
    // In full screen the bar of the browser is hidden, and the field of the page has no name.
    let web = Element(1, "AXWebArea", [], box(0, 0, 1200, 800), active: false)
    let field = Element(2, "AXTextField", ["浅海月 2天前更新"], box(400, 20, 300), parent: 1)
    let note = Element(3, "AXTextField", ["写评论"], box(100, 700, 300), parent: 1)
    #expect(short(Finder(world([web, field, note])).resolve("搜索猫")) == "type 2 猫 ↩")
    #expect(short(Finder(world([note])).resolve("搜索猫")) == "web 猫")
}
@Test func closingIsSomethingThatCanBeSeen() {
    #expect(Plan(Action(.key, chord: Chord("w"))).closes == false)
    #expect(Plan(Action(.key, chord: Chord("w", .command))).closes)
    #expect(Plan(Action(.press), Element(1, "AXCloseButton", [], box(0, 0))).closes)
}
@Test func passwordsAreNeverListed() {
    let s = Scene(world([Element(1, "AXSecureTextField", ["密码"], box(0, 0))]))
    #expect(!s.text.contains("密码"))
}
@MainActor @Test func plainCommandsAlwaysAskTheModel() async {
    let (f, d, m) = make(["打开 Safari":"open Safari", "下翻半页":"scroll down 50%", "鼠标移到分享":"hover 分享"])
    for q in ["打开 Safari", "下翻半页", "鼠标移到分享"] { await f.tell(q) }
    #expect(d.done == ["open Safari", "scroll 0 1 50", "hover 8"])
    #expect(m.asked == ["打开 Safari", "下翻半页", "鼠标移到分享"])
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
    let list = [Element(1, "AXButton", ["Empty Trash"], box(10, 10))]
    let (f, d, _) = make(["那些不要的都扔了吧": "click Empty Trash"], list)
    await f.tell("那些不要的都扔了吧")
    #expect(d.done.isEmpty && f.message.contains("Say “confirm”"))
    await f.tell("确定")
    #expect(d.done == ["press 1"])
}
@MainActor @Test func theRestComesAfterTheFirstStep() async {
    let (f, d, m) = make([
        "到浏览器里瞅瞅有没有新消息": "open Safari\nmore",
        "到浏览器里瞅瞅有没有新消息|已执行 open Safari，画面变了": "key cmd+r\nmore",
        "到浏览器里瞅瞅有没有新消息|已执行 open Safari，画面变了|已执行 key cmd+r，画面变了": "none",
    ])
    await f.tell("到浏览器里瞅瞅有没有新消息")
    #expect(d.done == ["open Safari", "key ⌘R"])
    #expect(m.asked.count == 3 && f.message.hasSuffix("✓"), "\(m.asked) \(f.message)")
}
@MainActor @Test func talkingToSomebodyElseChangesNothing() async {
    let (f, d, _) = make(["点删除":"click 删除", "妈你先吃吧": "none"], page + [Element(99, "AXButton", ["删除"], box(500, 700))])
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
@MainActor @Test func modelFailureNeverFallsBackToRules() async {
    let (f, d, m) = make([:])
    await f.tell("点分享")
    #expect(m.asked == ["点分享"] && d.done.isEmpty)
}
@MainActor @Test func prefillDoesNotGenerateBeforeThePause() async {
    let (f, d, m) = make(["那个再来一页空白的": "key cmd+t"])
    f.warm()
    try? await Task.sleep(nanoseconds: 30_000_000)
    let t = now()
    f.hearing(["那个再来一页空白的"], settled: true, at: t)
    f.tick(t + 0.3)
    try? await Task.sleep(nanoseconds: 30_000_000)
    #expect(m.asked.isEmpty && m.seen > 0)
    f.tick(t + 0.45)
    #expect(d.done.isEmpty)
    f.tick(t + 1.2)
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
    #expect(short(Finder(world([bar])).resolve("搜一下周杰伦")) == "blocked No site search field. Skipped external search.")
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
    #expect(s.targets[0].name == "Address and search bar")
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
    let (f, d, _) = make(["停一下": "key pause", "瞅瞅有没有新的": "open Safari"])
    var slept = 0
    f.sleep = { slept += 1 }
    await f.tell("停一下")
    #expect(slept == 0 && d.done == ["key Pause"])
    await f.tell("瞅瞅有没有新的")
    #expect(d.done.prefix(2) == ["key Pause", "open Safari"])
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
@MainActor @Test func spokenSiteNamesDoNotRequireSpellingTheDomain() async {
    let (f, d, _) = make(["去哔哩哔哩网页": "go bilibili.com", "看看维基百科": "go https://www.wikipedia.org/"])
    await f.tell("去哔哩哔哩网页")
    await f.tell("看看维基百科")
    #expect(d.done == ["web bilibili.com", "web https://www.wikipedia.org/"])
}

@Test func stepsAsTheModelWritesThem() throws {
    let s = try Step("drag a → b → c\nmore")
    #expect(s.action == "drag" && s.text == "a → b" && s.to == "c" && s.more)
    #expect(try !Step("scroll down").more)
    for bad in ["", "click", "none of it", "delete everything", "slide 进度"] {
        #expect(throws: Problem.invalid) { try Step(bad) }
    }
}

@MainActor @Test func questionsCanRequestActionsOrAnswers() async {
    let question = "这个页面上有什么"
    let request = "声音太小了，能帮我调一下吗"
    for (reply, expected) in [("key volumeup", ["key Volume +"]), ("none", []), ("say 要调高吗？", [])] {
        let (f, d, m) = make([question: "say 有搜索和分享按钮", request: reply])
        f.finish([question, "点分享"])
        await f.job?.value
        #expect(f.answering && f.message == "有搜索和分享按钮")
        await f.tell(request)
        #expect(m.scenes.last?.question == false && m.asked.last == request)
        #expect(d.done == expected)
    }
}

@Test func questionsReserveRoomForVisibleTextAndOCR() {
    var elements = (1...85).map { Element($0, "AXButton", ["工具按钮\($0)"], box(1, 20)) }
    for i in 1...8 {
        elements.append(Element(100+i, "AXStaticText", ["可见正文第\(i)行"], box(120, Double(i)*50), active: false))
    }
    elements.append(Element(7001, "OCR", ["补充文字"], box(180, 130), active: false))
    elements.append(Element(7002, "OCR", ["可见正文第2行"], box(120, 100), active: false))
    elements.append(Element(7003, "AXStaticText", ["屏外文字"], box(140, 2200), active: false))
    let s = Scene(world(elements), limit: 12, query: "页面上有哪些内容", question: true)
    #expect(s.text.contains("补充文字") && !s.text.contains("屏外文字"))
    for i in 1...8 { #expect(s.text.components(separatedBy: "可见正文第\(i)行").count == 2) }
}

@MainActor @Test func screenClaimsStayLimitedAndNoneDoesNotScroll() async {
    let q = "一共只有这些评论吗"
    let (f, d, _) = make([q:"say 确实只有两条评论。", "一个目这个到":"none"])
    await f.tell(q)
    #expect(f.message.contains("can’t confirm the total"))
    await f.tell("一个目这个到")
    #expect(d.done.isEmpty)
    #expect(Transcript.alternatives(["打开Crome"], apps: ["Chrome"]).contains("打开Chrome"))
    #expect(Transcript.alternatives(["打开Crome"], apps: ["Chrome","Cromex","Crome"]) == ["打开Crome"])
}
@Test func theListIsTheSameWhateverWasSaid() {
    // Otherwise it could not be read before somebody speaks.
    let links = (0..<200).map { Element(100 + $0, "AXLink", ["第 \($0) 篇讲黑洞的文章"], box(10, 10 + Double($0) * 3, 200)) }
    let w = world(page + links)
    let plain = Scene(w, limit: 30), asked = Scene(w, limit: 30, query: "打开第 187 篇讲黑洞的文章")
    #expect(plain == asked && plain.text == asked.text && plain.extra.isEmpty)
    #expect(asked.extra.hasPrefix("屏幕上还有：") && asked.extra.contains("第 187 篇讲黑洞的文章 ["))
    #expect(Prompt.whole(asked, "x").hasPrefix(Prompt.beginning(plain)))
    #expect(asked.targets.contains { $0.element.label == "第 187 篇讲黑洞的文章" })
}
@Test func marksTellWhatWasReallyDone() {
    var t = Talk(), stream = SpeechWindow()
    stream.commit("先收藏再分享")
    t.begin("先收藏再分享", id: stream.latest)
    t.did("click 收藏")
    t.saw("画面没变")
    t.failed("click ?分享", "没找到")
    stream.remember(t)
    #expect(stream.history().first == "「先收藏再分享」【已执行 click 收藏，画面没变；未完成 click ?分享，没找到】")
}
@MainActor @Test func speakingAgainStopsTheThinkingAndKeepsTheWords() async {
    let (f, d, m) = make(["帮我把那个弄一下": "click \(name(6))", "还有分享": "click 分享"])
    m.slow = 0.2
    f.hearing(["帮我把那个弄一下"], settled: true)
    f.finish()
    try? await Task.sleep(nanoseconds: 60_000_000)
    #expect(f.phase == .planning)
    f.hearing(["还有分享"])
    #expect(f.phase == .idle)
    f.finish()
    for _ in 0..<4 { await f.job?.value }
    #expect(d.done == ["press 8"], "\(m.asked)")
}
@MainActor @Test func theModelCutsOutWhatIsWritten() async {
    let (f, d, _) = make(["帮我搜搜多伦多好吃的火锅": "type 多伦多好吃的火锅", "打字说好的收到": "type 好的收到"], page.filter { $0.id != 4 } + [
        Element(4, "AXTextField", ["搜索"], box(200, 10, 400), parent: 90), Element(90, "AXWebArea", [], box(0, 0, 1200, 800), active: false),
    ])
    await f.tell("帮我搜搜多伦多好吃的火锅")
    #expect(d.done == ["type 4 多伦多好吃的火锅"], "\(f.message)")
    await f.tell("打字说好的收到")
    #expect(d.done.last?.contains(" 好的收到") == true, "\(d.done) \(f.message)")
    let before = d.done
    await f.tell("输入你好")
    #expect(d.done == before)
}
@Test func screenPreloadingFollowsSpeech() {
    var window = PreloadWindow()
    #expect(!window.active(at: 0))
    window.heard(at: 1)
    #expect(window.active(at: 1))
    #expect(window.active(at: 20.9))
    window.heard(at: 20.9)
    #expect(window.active(at: 21))
    #expect(!window.active(at: 41))
    window.heard(at: 60)
    #expect(window.active(at: 60))
    #expect(!window.active(at: 80))
}

@Test func speechWindowCountsCharactersNotAnnotations() {
    var stream = SpeechWindow()
    stream.commit(String(repeating: "甲", count: 96))
    stream.mark(stream.latest, "已完成")
    stream.update("十三")
    stream.update("十三杠五那一局")
    #expect(stream.live.count == 100 && stream.live.hasSuffix("甲十三杠五那一局"))
    stream.commit("十三杠五那一局")
    #expect(stream.history().count == 2)
    #expect(stream.history(excluding: stream.latest).first?.contains("已完成") == true)
    stream.commit(String(repeating: "新", count: 110))
    #expect(stream.live == String(repeating: "新", count: 100))
    #expect(stream.history().count == 3)
    let english = "Please keep the entire first part of my request " + String(repeating: "abc ", count: 50)
    stream.commit(english)
    for n in 1...4 { stream.commit("第\(n)条") }
    let preloaded = stream.history()
    stream.commit("现在执行")
    #expect(stream.history(excluding: stream.latest) == preloaded)
    #expect(preloaded == ["「\(english)」", "「第1条」", "「第2条」", "「第3条」", "「第4条」"])
    #expect(stream.history().count == 5 && stream.history().first == "「第1条」")
}
@MainActor @Test func modelChoosesTheActionWithoutKeywordApproval() async {
    for (words, reply, expected) in [
        ("我觉得声音太小了", "key volumeup x1", "key Volume +"),
        ("我都快听不见了", "key volumeup x2", "key Volume + ×2"),
        ("这也太吵了吧", "key volumedown", "key Volume −"),
        ("It's too quiet", "key volumeup", "key Volume +"),
        ("音量放到一半", "volume 50", "volume 50"),
        ("眼睛有点累", "key brightnessdown", "key Brightness −"),
        ("刚刚没看清上一段", "scroll up", "scroll 0 -1 85"),
        ("这个窗口不用了", "key cmd+w", "key ⌘W"),
        ("你只关了一个呀", "key cmd+w", "key ⌘W"),
        ("点稍后再看", "click 分享", "press 8"),
        ("声音调小一点", "key volumeup", "key Volume +"),
    ] {
        let (f, d, m) = make([words: reply])
        await f.tell(words)
        #expect(m.asked == [words] && d.done == [expected], "\(words) \(d.done) \(f.message)")
    }
}

@MainActor @Test func absoluteVolumeStillRequiresAValidParameter() async {
    for value in ["-1", "101", "NaN"] {
        let (f,d,_) = make(["声音调一下": "volume " + value])
        await f.tell("声音调一下")
        #expect(d.done.isEmpty)
    }
}

@MainActor @Test func generatedTextPreservesThePayload() async {
    for (words, answer) in [
        ("帮我在这里写下订单号12345", "type 135"),
        ("输入订单号12345", "type 1234"),
        ("输入「明天不用开会」", "type 明天开会"),
        ("输入「Hello, World!」", "type Hello World"),
    ] {
        let (f, d, _) = make([words: answer])
        await f.tell(words)
        #expect(d.done.isEmpty, "\(words) \(d.done)")
    }
    // A truncated identifier cannot be silently repaired or submitted.
    let (search, desk, _) = make(["搜索订单12345": "search 123"])
    await search.tell("搜索订单12345")
    #expect(desk.done.isEmpty)
    let (f, d, _) = make(["输入订单号12345": "type 订单号12345"])
    await f.tell("输入订单号12345")
    #expect(d.done == ["type 4 订单号12345"])
}

@MainActor @Test func verifyGeneratedAddresses() async {
    for address in ["example.org", "wikipedia.org.example.org", "wikipedia.org/other", "example.org/?q=abc"] {
        let (f, d, _) = make(["看看维基百科": "go " + address])
        await f.tell("看看维基百科")
        #expect(d.done.isEmpty)
    }
    let (f, d, _) = make(["去那个新网站看看": "go example.org"])
    await f.tell("去那个新网站看看")
    #expect(d.done.isEmpty && f.needsConfirmation && f.message.contains("example.org"))
    await f.tell("确定")
    #expect(d.done == ["web example.org"])
}

@MainActor @Test func failedLaunchDoesNotRefreshThePreviousWindow() async {
    let words = "到浏览器里瞅瞅有没有新消息"
    let (f, d, m) = make([words: "open Safari\nmore", words + "|已执行 open Safari，画面没变": "key cmd+r"])
    d.echo = .silent
    await f.tell(words)
    #expect(d.done == ["open Safari"] && m.asked.count == 1)
    #expect(f.phase == .idle && f.message.contains("did not appear"))
}

@Test func explicitAddressesAndNamedSitesHaveDifferentScope() throws {
    let page = try #require(Plan.address("https://github.com/AlexW6385/SugarDive"))
    #expect(Plan.addressDecision(page, in: "打开 https://github.com/AlexW6385/SugarDive") == .allow)
    #expect(Plan.addressDecision(page, in: "打开 GitHub") == .reject)
    let home = try #require(Plan.address("github.com"))
    #expect(Plan.addressDecision(home, in: "去 GitHub") == .allow)
    #expect(Plan.addressDecision(home, in: "去 github.com.example.org") == .reject)
    #expect(Plan.addressDecision(home, in: "去 mygithub") == .ask)
}

@Test func searchPreservesQuotedText() {
    #expect(!Plan(Action(.web, text: "明天开会")).matchesContent(in: "搜索「明天不开会」"))
    #expect(Plan(Action(.web, text: "weather tomorrow")).matchesContent(in: "查一下明天天气"))
}

@MainActor @Test func modelCanDeclineFeedbackAndRepeatedCloseNeedsVerification() async {
    for (q, reply) in [
        ("你只关了一个呀", "none"), ("不是没让你调低音量啊", "say 明白了"),
        ("你看看现在是不是单曲循环", "say 这里看不出播放模式"), ("现在是不是静音", "none"),
        ("把这个玩意给我关了", "key cmd+w x4"),
    ] {
        let (f, d, m) = make([q: reply])
        await f.tell(q)
        #expect(m.asked == [q] && d.done.isEmpty, "\(q) \(d.done)")
    }
}

@MainActor @Test func repeatTheLastTabOnce() async {
    let (f, d, _) = make(["no new ta": "key cmd+t", "do it again": "key cmd+t"])
    await f.tell("no new ta")
    await f.tell("uh do it again")
    #expect(d.done == ["key ⌘T", "key ⌘T"], "\(d.done)")
}

@MainActor @Test func repeatedAppOpenStopsAndQuitAddressesTheApp() async {
    let q = "瞅瞅有没有新的"
    let (f, d, _) = make([q: "open Safari\nmore", q + "|已执行 open Safari，画面变了": "open Safari\nmore",
                          "不是这个App把这个App关掉": "quit Google Chrome"])
    await f.tell(q)
    #expect(d.done == ["open Safari"])
    await f.tell("不是这个App把这个App关掉")
    #expect(d.done == ["open Safari", "quit Google Chrome"], "\(d.done)")
}

@MainActor @Test func dictateHereKeepsTheLiteral() async {
    let q = "嗯在这里输入一下说嗯你去看一下日志现在还是有些问题你看看是什么原因"
    let (f, d, _) = make([Reader.command(q):"type 你去看一下日志现在还是有些问题你看看是什么原因","输入「一下说嗯」":"type 一下说嗯"])
    await f.tell(q)
    #expect(d.done == ["type 4 你去看一下日志现在还是有些问题你看看是什么原因"], "\(d.done)")
    await f.tell("输入「一下说嗯」")
    #expect(d.done.last == "type 4 一下说嗯")
}

@MainActor @Test func exactVolumeUsesTheModel() async {
    let (f, d, _) = make(["音量调到百分之十": "volume 10"])
    d.echo = .silent
    await f.tell("音量调到百分之十")
    #expect(d.done == ["volume 10"])
    #expect(!f.message.contains("✓"))
    #expect(Plan(Action(.key, chord: Chord("volumeup"))).effect(.silent) != "音量变了")
    #expect(Reader.volume("把系统音量设为百分之五十五") == 55)
    #expect(Reader.volume("set volume to 35%") == 35)
    #expect(Reader.volume("音量调到百分之零") == 0)
    #expect(Reader.volume("音量调到百分之一百") == 100)
    #expect(Reader.volume("音量调到101%") == nil)
    #expect(Reader.volume("输入音量调到10%") == nil)
    #expect(Reader.volume("音量调到1.5%") == nil)
}

@MainActor @Test func unchangedScreenDoesNotGetTheSameClickTwice() async {
    let q = "帮我把那个弄一下"
    let (f, d, _) = make([q: "click 分享\nmore", q + "|已执行 click 分享，画面变了": "click 分享\nmore"])
    await f.tell(q)
    #expect(d.done == ["press 8"] && f.message.contains("repeated"))
}

@MainActor @Test func browserSpeechRegression() async {
    let (f, d, _) = make(["把这个Chrome整个全屏":"key ctrl+cmd+f","我说切换到左边那个标签页":"key shift+ctrl+tab","再新建一个":"key cmd+t"])
    await f.tell("把这个Chrome整个全屏")
    #expect(d.done == ["key " + Chord("f", [.command,.control]).symbol], "\(d.done) \(f.message)")
    await f.tell("我说切换到左边那个标签页")
    #expect(d.done.last == "key " + Chord("tab", [.shift,.control]).symbol)
    await f.tell("再新建一个")
    #expect(d.done.last == "key ⌘T")
    #expect(Reader.tabCount("不是呃把现在最后四个标签也都关掉") == 4)
    #expect(Reader.tabCount("关掉四个标签页从最后开始") == 4)
}

@MainActor @Test func searchReferenceRegression() async {
    let (f,d,m) = make(["搜索fish on bush":"search fish on bush","不是搜我刚才说的那个名字":"search fish on bush","就是这个搜索框能看到吗":"say 能看到"], [
        Element(1,"AXWebArea",[],box(0,0,1000,760)),
        Element(2,"AXTextField",[],box(150,440,380),parent:1),
        Element(3,"AXButton",["搜索召唤师"],box(540,440,100),parent:1)
    ])
    await f.tell("搜索fish on bush")
    d.world.snapshot.focus = 2
    await f.tell("就是这个搜索框能看到吗")
    #expect(m.scenes.last?.historyForLog.joined().contains("fish on bush") == true)
    await f.tell("不是搜我刚才说的那个名字")
    #expect(d.done.last == "type 2 fish on bush ↩", "\(d.done) \(f.message)")
}

@MainActor @Test func openActualCopiedLink() async {
    let (f,d,m) = make(["去这个复制的网页网址":"clipboard open","去这个复制的网址啊":"clipboard open","我觉得你的这个输入限制太严格了":"none"])
    d.copiedLink = "https://www.bilibili.com/video/example?x=1"
    await f.tell("去这个复制的网页网址")
    await f.tell("去这个复制的网址啊")
    await f.tell("我觉得你的这个输入限制太严格了")
    #expect(d.done == Array(repeating: "web https://www.bilibili.com/video/example?x=1", count: 2))
    #expect(m.asked.count == 3)
}
@MainActor @Test func composeWithoutVerbatimText() async {
    let q = "帮我写一句祝福"
    let (f,d,_) = make([q:"type 生日快乐！"])
    await f.tell(q)
    #expect(d.done == ["type 4 生日快乐！"], "\(f.message)")
}

@MainActor @Test func replayFollowUpWithoutPronoun() async {
    let (f,_,m) = make(["打开第二局的结果": "click 分享", "十三杠五那一局": "say 确认这一局？"])
    await f.tell("打开第二局的结果")
    await f.tell("十三杠五那一局")
    let history = m.scenes.last?.historyForLog.joined() ?? ""
    #expect(history.contains("打开第二局的结果") && !history.contains("十三杠五那一局"))
    #expect(m.asked.last == "十三杠五那一局")
}

@Test func replayUnlabelledSearchAndPrefix() {
    let w = world([Element(1,"AXTextField",[],box(50,300,230)),
                   Element(2,"AXButton",["搜索召唤师"],box(290,300,80))], focus: 1)
    let a = Scene(w, past: ["音量小一点"])
    let b = Scene(w, past: ["音量小一点"], query: "再小一点")
    #expect(Prompt.whole(b,"再小一点").hasPrefix(Prompt.beginning(a)))
    #expect(Prompt.whole(b,"再小一点").hasSuffix("<|im_start|>user\n再小一点<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"))
    let q = Scene(w, query: "搜索框能看到吗", question: true)
    #expect(q.text.contains("已聚焦，旁边按钮「搜索召唤师」"))
    #expect(Reader.volume("音量调到百分百") == 100)
    #expect(Reader.volume("音量调到百分之百") == 100)
    #expect(Reply.of("十六啊") == .number(16))
    #expect(Reply.of("点击编号十六") == .number(16))
}

@MainActor @Test func persistentTimelineReopens() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("history.log")
    let first = LogReport(url)
    first.record("listening on")
    first.add("模型原始输出 #1","</script><script>alert(1234)</script>")
    first.finish()
    let old = try Data(contentsOf: first.url)
    // Simulate an older viewer while keeping the archive token and event bytes intact.
    let viewer = String(decoding: old, as: UTF8.self)
    #expect(viewer.contains("article.pause"))
    try viewer.replacingOccurrences(of: "article.pause", with: "article.legacy")
        .write(to: first.url, atomically: true, encoding: .utf8)
    let next = LogReport(url)
    next.record("listening off")
    try await next.save()
    let all = try Data(contentsOf: next.url)
    #expect(all.starts(with: old) && all.count > old.count)
    #expect(!String(decoding: all, as: UTF8.self).contains("alert(1234)"))
    #expect(FileManager.default.fileExists(atPath: next.url.appendingPathExtension("live.html").path))
}

@Test func fieldSelectionBelongsToTheCurrentScene() throws {
    let w = world([
        Element(1, "AXTextField", ["标题"], box(80, 60)),
        Element(2, "AXSearchField", ["站内搜索"], box(80, 200))
    ], focus: 1)
    let scene = Scene(w)
    let prefix = Prompt.beginning(scene)
    #expect(prefix.hasPrefix(Prompt.start))
    #expect(Prompt.start.contains("scroll ") && !Prompt.start.contains("click 名称"))
    #expect(prefix.contains("页面工具") && prefix.contains("@2 站内搜索"))
    #expect(scene.grammar.contains("@2 "))
    let input = try Step("type @2 测试", scene: scene)
    let query = try Step("search @2 测试", scene: scene)
    let finder = Finder(w)
    #expect(short(try #require(finder.take(input, scene))) == "type 2 测试")
    #expect(short(try #require(finder.take(query, scene))) == "type 2 测试 ↩")
    #expect(throws: Problem.invalid) { try Step("type @3 测试", scene: scene) }
    #expect(throws: Problem.invalid) { try Step("type 测试", scene: scene) }
    #expect(try Step("type @2 测试", scene: Scene(world())).text == "@2 测试")
}

@Test func distinguishClaimsFromQuestions() {
    for answer in ["收到，已执行。", "明白了，打开 Chrome 里的新标签页。", "抱歉。现在为您打开新标签页。", "Done.", "I've opened Chrome."] {
        #expect(Reader.checkedReply(answer) != answer)
    }
    for answer in ["搜索框在上方", "点击刷新按钮即可", "要现在打开吗？", "我没有执行。", "请说明目标"] {
        #expect(Reader.checkedReply(answer) == answer)
    }
}

@MainActor @Test func anAcknowledgementCannotStandInForAnAction() async {
    let q = "帮我打开一个标签页"
    let (f, d, m) = make([q: "say 收到，已执行。"])
    await f.tell(q)
    #expect(m.asked == [q, q] && d.done.isEmpty)
    #expect(f.message.contains("No action taken"))
    await f.tell("继续")
    let history = m.scenes.last?.historyForLog.joined() ?? ""
    #expect(history.contains("未执行操作") && !history.contains("收到，已执行"))
    #expect(!history.contains("请直接选工具"))
}

@MainActor @Test func correctedPlanGoesThroughNormalExecutionOnce() async {
    let q = "open a new tab"
    let (f, d, m) = make([q: "say 已为您打开新标签页。",
        q + "|未完成 say，未执行操作。若要求操作，请直接选工具": "key cmd+t",
        "你看到什么": "say 搜索框在上方"])
    await f.tell(q)
    #expect(d.done == ["key ⌘T"])
    await f.tell("你看到什么")
    #expect(m.scenes.last?.historyForLog.joined().contains("已执行 key cmd+t") == true)
    await f.tell("好的谢谢")
    #expect(m.scenes.last?.historyForLog.joined().contains("仅回复，未执行操作：搜索框在上方") == true)
    #expect(d.done.count == 1)
}

@MainActor @Test func dispatchedActionShowsOnlyTheAction() async {
    let (f, d, m) = make(["打开新标签页": "key cmd+t"])
    d.echo = .responded
    await f.tell("打开新标签页")
    #expect(f.message == "Press ⌘T ✓")
    await f.tell("刚才做了什么")
    #expect(m.scenes.last?.historyForLog.last == "「打开新标签页」【已执行 key cmd+t】")
    #expect(d.done == ["key ⌘T"])
}

@MainActor @Test func questionWithFalseClaimDoesNotTriggerAnActionRetry() async {
    let q = "你刚才做了什么"
    let (f, d, m) = make([q: "say 已经打开了网页。"])
    await f.tell(q)
    #expect(m.asked == [q] && d.done.isEmpty)
    #expect(!f.message.contains("已经打开"))
}

@MainActor @Test func brightnessPercentageAndStepsAreDistinct() async throws {
    let (flow, desk, _) = make(["亮度调到零":"brightness 0", "亮度调到五十":"brightness 50",
                                "亮度调到一百":"brightness 100", "再亮一点":"key brightnessup"])
    for input in ["亮度调到零", "亮度调到五十", "亮度调到一百", "再亮一点"] { await flow.tell(input) }
    #expect(desk.done == ["brightness 0","brightness 50","brightness 100","key Brightness +"])
    #expect(Scene(world(page)).grammar.contains("\"brightness \""))
    for value in ["-1","101","2.5","50%"] {
        #expect(throws: Problem.invalid) { try Plan(Action(.brightness, text: value)).check() }
    }
}

@Test func replaceOnlyWhenSubmittingIntoAField() throws {
    let field = Element(1,"AXTextField",["输入关键字搜索"],box(20,40,200))
    let w = world([field], focus: 1)
    let search = try #require(Finder(w).siteSearch("月光"))
    #expect(search.replacesQuery)
    #expect(!Plan(Action(.type, text: "月光"), field).replacesQuery)
    #expect(!Plan(Action(.type, text: "1+2", submit: true, harmless: true)).replacesQuery)
}

@MainActor @Test func pauseRecordsTheUtteranceOnlyOnce() async {
    let (f, _, model) = make(["打开Chrome": "none"])
    var lines = [String]()
    f.detail = { lines.append($0) }
    f.finish(["嗯打开Chrome"], reason: "停顿 1.12 秒")
    await f.job?.value
    #expect(lines.filter { $0.hasPrefix("停顿 ") } == ["停顿 1.12 秒 · 嗯打开Chrome"])
    #expect(!lines.contains { $0.contains("HEARD「") || $0.contains("==== REQUEST") })
    #expect(model.asked == ["打开Chrome"])
}

@MainActor @Test func searchDoesNotCopyThePreviousFieldValue() async {
    let field = Element(1,"AXSearchField",["林俊杰冻结"],box(20,40,200))
    let (f, d, _) = make(["搜索冻结":"search 林俊杰冻结"], [field])
    await f.tell("搜索冻结")
    #expect(d.done == ["type 1 冻结 ↩"])
}

@Test func everyAdvertisedToolHasMatchingGrammarAndParser() throws {
    let scene = Scene(world(page), query: "有哪些快捷键和 F5")
    let prompt = Prompt.whole(scene, "有哪些快捷键和 F5")
    for tool in ToolSpec.system + ToolSpec.pageTools(fieldCount: scene.inputFields.count) + ToolSpec.responses {
        #expect(prompt.contains(tool.help))
        #expect(scene.grammar.contains(tool.rule))
    }
    for name in Chord.spoken {
        #expect(scene.grammar.contains("\"\(name)\""))
        #expect(prompt.contains(name))
        #expect(Chord(written: name) != nil)
    }
    #expect(Chord.spoken.count == Set(Chord.spoken).count)
    #expect(try Step("key f12", scene: scene).text == "f12")
    #expect(try Step("key forwarddelete", scene: scene).text == "forwarddelete")
}

@Test func feedbackOnlyClaimsWhatWasObserved() {
    let volume = Plan(Action(.volume, text: "50"))
    #expect(Trace.observation(volume, .changed).contains("50%"))
    #expect(Trace.observation(volume, .silent).contains("not detected"))
    #expect(Trace.observation(Plan(Action(.key, chord: Chord("t", .command))), .responded) == "Window responded")
}

@Test func literalKeysAndDesktopHaveUnambiguousOutputs() throws {
    for (q, expected) in [("press F","f"),("按一下f键啊","f"),("呃按一下f","f"),("按一下键盘F","f"),("press 7","7"),("按 F1","f1"),("你回到主屏幕吧","f11"),("show desktop","f11")] {
        let s = Scene(world([]), query: q)
        #expect(s.grammar == "root ::= \"key \(expected)\"")
        guard case .act(let p) = Finder(world([])).take(try Step("key " + expected, scene: s), s) else {
            Issue.record("Missing key action"); continue
        }
        #expect(p.action.chord == Chord(expected))
    }
    for q in ["不要按F", "press F?", "type F", "press F then go back", "不要回到主屏幕"] {
        #expect(Reader.literalKey(q) == nil)
    }
    #expect(Reader.checkedReply("正在返回主屏幕。").contains("No action"))
}

@MainActor @Test func stableWordsFlushAudioBeforeDispatch() async {
    let (f,d,m) = make(["按一下F":"key f"])
    var flushed = false
    f.recognizing = { true }
    f.finalizeSpeech = { flushed = true }
    f.hearing(["按一下"], at: 100)
    f.tick(102.1)
    #expect(flushed && m.asked.isEmpty)
    f.recognizing = { false }
    f.hearing(["按一下F"], settled: true, at: 102.2)
    f.tick(102.4)
    #expect(m.asked.isEmpty)
    f.tick(104.4)
    await f.job?.value
    #expect(m.asked == ["按一下F"] && d.done == ["key F"])
}

@MainActor @Test func playbackClockGroundsQuestionsAndLongSeeks() async {
    func clock(_ at: String) -> [Element] {
        [Element(50, "AXStaticText", [at + " / 12:00"], box(100, 700, 100), active: false)]
    }
    let (f,d,m) = make([:],clock("10:00"))
    await f.tell("这个视频一共多长")
    #expect(f.message.contains("12:00"))
    var times = ["07:30", "05:00", "02:30", "01:00"]
    d.onPerform = { desk in
        if !times.isEmpty { desk.world = world(clock(times.removeFirst())) }
    }
    await f.tell("进度条拖到第一分钟")
    #expect(d.done == ["key ← ×30","key ← ×30","key ← ×30","key ← ×18"])
    #expect(m.asked.isEmpty)
    let finder = Finder(world(clock("03:00")))
    for (q,seconds) in [("进度条拖到百分之百",720),("进度条拖到百分之零",0),("进度条切到百分之七十五",540),("进度条切到第八分钟",480),("那你回到第五分钟",300)] {
        guard case .act(let p) = finder.playbackRequest(q) else { Issue.record("Missing seek for \(q)"); continue }
        #expect(p.seekSeconds == Double(seconds))
    }
    #expect(finder.playbackRequest("为什么回不到第一分钟") == nil)
    #expect(finder.playbackRequest("不要跳到第八分钟") == nil)
    #expect(Plan.currentPage("在这个网页上去哔哩哔哩")?.currentTab == true)
    #expect(Plan.currentPage("不要在这个网页上去哔哩哔哩") == nil)
    let (g,still,_) = make([:],clock("10:00"))
    await g.tell("进度条拖到第一分钟")
    #expect(still.done.count == 1 && g.message.contains("verify"))
}

@MainActor @Test func pageRequestsNeverQuitTheBrowser() async {
    let (f,d,_) = make(["把这个页面关一下":"quit Google Chrome", "麻烦关一下这个页面":"key cmd+q"])
    await f.tell("把这个页面关一下")
    #expect(d.done.isEmpty || d.done == ["key ⌘W"])
    await f.tell("麻烦关一下这个页面")
    #expect(!d.done.contains("key ⌘Q") && !d.done.contains("quit Google Chrome"))
}

@MainActor @Test func videoSpeechDoesNotAuthorizeSearch() async {
    let (f,d,_) = make(["around the":"search around the"],[Element(51,"AXStaticText",["0:20 / 3:00"],box(100,700,100),active:false)])
    await f.tell("around the")
    #expect(d.done.isEmpty)
}
