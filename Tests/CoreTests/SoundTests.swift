import Testing

@testable import Core

/// What the recognizer of macOS returned for its own synthetic voices, some of them very unclear, and
/// everyday sentences that are not for us.
@MainActor private func say(_ versions: [String], after first: String? = nil, _ elements: [Element] = page)
    async -> (Flow, [String])
{
    let desk = FakeDesk(world(elements))
    let flow = Flow(desk)
    flow.warm()
    for _ in 0..<5 { await Task.yield() }
    if let first {
        flow.submit(first)
        await flow.job?.value
    }
    flow.finish(versions)
    for _ in 0..<4 {
        await flow.job?.value
        await Task.yield()
    }
    return (flow, desk.done)
}
@MainActor private func result(_ f: Flow, _ done: [String]) -> String {
    if let t = f.ticket { return short(t.plan) }
    return f.choices.isEmpty ? done.last ?? "nothing" : "choose \(f.choices.count)"
}

@MainActor @Test func theFirstWordIsOftenMisheard() async {
    for (heard, want) in [
        ("脸右边的收藏", "press 7"), ("连分享", "press 8"), ("天搜索框", "focus 4"), ("烟最后一个播放", "press 15"),
        ("先那个分享按钮", "press 8"),
        ("霜鸡项目", "doubleClick 11"), ("下翻半夜", "scroll 0 1 50"), ("回道顶部", "scroll 0 -1 0"), ("点首藏", "choose 2"),
        ("点分想", "press 8"), ("双井项目", "doubleClick 11"),
    ] {
        let (f, done) = await say([heard])
        #expect(result(f, done) == want, "\(heard): \(f.message)")
    }
    // 所有 sounds a little like 缩放 and 搜索, but only an app can be meant. One other app is open.
    let (g, opened) = await say(["切换到所有", "切换到锁", "切换到"])
    #expect(result(g, opened) == "open Safari ?", "\(g.message)")
    // A real word that sounds like it keeps its meaning.
    let (f, done) = await say(["连接"], [Element(1, "AXButton", ["连接"], box(10, 10))])
    #expect(result(f, done) == "press 1")
}
@MainActor @Test func anAppThatWasNotUnderstoodCanBeChosen() async {
    let desk = FakeDesk(world())
    desk.world.apps = Index(
        apps.map { Element($0.id, "app", $0.names, state: "running", place: .app) }, names)
    let flow = Flow(desk)
    func hear(_ versions: [String]) async {
        flow.finish(versions)
        for _ in 0..<4 {
            await flow.job?.value
            await Task.yield()
        }
    }
    await hear(["切换到所有"])
    #expect(flow.choices.map { $0.target!.label } == ["Safari", "微信", "系统设置", "备忘录", "Visual Studio Code"])
    #expect(flow.message.hasPrefix("Which app?"))
    await hear(["第二个"])
    #expect(desk.done == ["open 微信"])
    // One that comes much closer than the others is the one.
    desk.world.front = apps[0]
    await hear(["切换到pro", "切换到from", "切换到Prom"])
    #expect(desk.done.last == "open Google Chrome")
    // 打开 can mean anything, so it is not answered with a list.
    await hear(["打开所有"])
    #expect(flow.choices.isEmpty && flow.message.hasPrefix("Couldn’t"))
}
@MainActor @Test func aLostFirstSyllableIsMadeUpFor() async {
    let plain = [Element(1, "AXButton", ["分享"], box(10, 10))]
    for (heard, want) in [("回去/去", "open Safari ?"), ("建标签页", "press New Tab ?"), ("示编号", "nothing")] {
        let (f, done) = await say(heard.components(separatedBy: "/"), plain)
        #expect(result(f, done) == want, "\(heard): \(f.message)")
    }
}
@MainActor @Test func aMisheardStepIsStillAStep() async {
    let (g, done) = await say(["然后连左边的收藏"])
    #expect(result(g, done) == "press 6 ?", "\(g.message)")
}
@MainActor @Test func theClosestCommandIsTaken() async {
    for (heard, want) in [
        ("连锁原则收藏/连说原则收藏", "press 6 ?"), ("2分小/两分小", "press 8 ?"), ("小高半夜/小高大姐/小高大爷", "scroll 0 1 50 ?"),
        ("玩笑滚/玩效果/玩笑果", "scroll 0 1 85 ?"), ("回到几部/回到几步", "scroll 0 -1 0 ?"),
        ("回到进度/回到家/回到记录", "scroll 0 -1 0 ?"),
        ("脸下来/撵下来/连下来", "press 5 ?"), ("有见只眼睛分享/又见只眼睛分享/六见只眼睛分享", "rightClick 8 ?"),
        ("我知道最下面/我到最下面/我要最下面", "scroll 0 1 0 ?"),
        ("免费小/免费箱", "press 8 ?"), ("联系播放/联系要播放/联系人播放", "choose 3"), ("双翼飞翔", "doubleClick 8 ?"),
        ("轩辕/萱萱", "press Select All ?"),
        ("也有点的收藏/也有点子收藏/也有一个收藏", "press 7 ?"), ("要对下面/让对下面/要最下面", "scroll 0 1 0 ?"),
    ] {
        let (f, done) = await say(heard.components(separatedBy: "/"))
        #expect(result(f, done) == want, "\(heard): \(f.message)")
    }
}
@MainActor @Test func aLaterVersionMayBeCloser() async {
    for (heard, want) in [
        ("打开Cm/打开Come/打开Km", "choose 2"), ("切换到from/切换到Chrome/切换到pro", "open Google Chrome"),
        // Two apps for one sound are a question. The same one in two spellings is not.
        ("切换到Safari/切换到所有/切换到微信", "choose 2"), ("打开Safari/打开safari", "open Safari"),
    ] {
        let (f, done) = await say(heard.components(separatedBy: "/"))
        #expect(result(f, done) == want, "\(heard): \(f.message)")
    }
}
@MainActor @Test func answersCountByTheirSound() async {
    for (first, heard, want) in [
        ("点分享", "却定", "press 8"), ("点收藏", "坐便的", "press 6"), ("点收藏", "帝二个", "press 7"),
        ("点播放", "昨天的/中间的", "press 14"),
    ] {
        let (f, done) = await say(heard.components(separatedBy: "/"), after: first)
        #expect(done.last == want, "\(first), \(heard): \(f.message)")
    }
}
@MainActor @Test func everydaySentencesAreNotCommands() async {
    let sentences = [
        "今天晚上吃什么", "我觉得这个不错", "你到哪里了", "等我一下", "这个多少钱", "明天有课吗", "我先去洗澡", "外面下雨了", "你看过那个电影吗", "他说他不来了",
        "好像有点问题", "帮我倒杯水", "我马上回来", "你吃饭了没有", "这个怎么弄", "我不知道", "没关系", "谢谢你", "不客气", "早上好", "晚安", "周末去哪玩",
        "作业写完了吗", "老师今天没来", "太贵了", "有点冷", "开心一点", "再见", "哈哈哈", "没事没事", "你在干嘛", "我在写代码", "这个地方要改一下",
        "我们先开会", "电话打不通", "快递到了", "超市几点关门", "点外卖吧", "要不要喝咖啡", "今天好累", "我想睡觉", "那怎么办", "随便你", "真的假的",
        "听说他换工作了", "下周考试", "成绩出来了", "图书馆人很多", "车来了", "慢慢来", "别着急", "这首歌好听", "灯关了吗", "门锁了没有",
        "钥匙在哪", "手机没电了", "充电器借我一下", "网好慢", "密码是多少", "我听不清", "到时候再说", "应该没问题", "让我想想", "中午一起吃饭", "他昨天生病了",
        "天气真好", "这边太吵了", "往前走一百米", "左转然后右转", "在二楼", "最后一天", "第一次来", "下一站是哪", "上一次是什么时候", "关上门", "放点音乐",
        "点一首歌", "选哪个好", "这个更好看", "颜色有点深", "你喜欢哪个", "我都可以", "便宜一点", "能不能快一点", "欢迎光临", "请问洗手间在哪", "一共三十五块",
        "收您一百", "找您六十五", "欢迎下次再来", "把灯打开", "再说一遍",
    ]
    let taken = await withTaskGroup(of: String?.self) { group in
        for s in sentences {
            group.addTask { @MainActor in
                let (f, done) = await say([s])
                return f.ticket == nil && f.choices.isEmpty && done.isEmpty ? nil : "\(s): \(f.message)"
            }
        }
        var out = [String]()
        for await t in group { if let t { out.append(t) } }
        return out
    }
    // 点一首歌 is one sound away from 下一首歌.
    #expect(taken == ["点一首歌: Press Next ✓"], "\(taken.joined(separator: "\n"))")
}

@Test func namesAreSpelledAsTheRecognizerWritesThem() {
    let hints = Transcript.hints(["Purple Planet Archive", "点赞（12）", "a", "收藏"], apps: ["SugarDive", "sugardive"]).components(separatedBy: "/")
    #expect(hints.prefix(3) == ["SUGAR DIVE", "打 开 SUGAR DIVE", "切 换 到 SUGAR DIVE"])
    #expect(hints.contains("PURPLE PLANET ARCHIVE") && hints.contains("点 赞") && hints.contains("收 藏") && !hints.contains("A"))
    #expect(Transcript.hints((1...300).map { n in "name " + String(repeating: "x", count: n % 20 + 1) + String(repeating: "y", count: n / 20) }, apps: []).components(separatedBy: "/").count <= 120)
}
@Test func transcriptsAreWrittenAsPeopleWrite() {
    let names = ["SugarDive", "GitHub", "Google Chrome", "Chrome", "收藏"]
    for (raw, want) in [
        ("打开 GITHUB 找到 SUGAR DIVE 这个项目", "打开GitHub找到SugarDive这个项目"), ("OPEN GOOGLE CHROME", "open Google Chrome"),
        ("NO I MEAN THE LEFT ONE", "no I mean the left one"), ("往下翻", "往下翻"), ("", ""),
    ] { #expect(Transcript.tidy(raw, names: names) == want) }
}
@Test func sumsAreSpokenInWords() {
    for (q, a) in [("二十加三十是几", "20+30"), ("一百五乘以三", "150*3"), ("一千零二加九", "1002+9"), ("三点五加二", "3.5+2")] {
        #expect(Sum.said(q) == a, "\(q)")
    }
    for q in ["点一下加号", "三国", "第二个"] { #expect(Sum.said(q) == nil, "\(q)") }
}

@Test func spacesCanChangeOnlyForAnUnambiguousSpokenAppName() {
    let apps = ["Paper Plane", "SkyBook"]
    #expect(Transcript.alternatives(["打开paperplane"], apps: apps) == ["打开paperplane", "打开Paper Plane"])
    #expect(Transcript.alternatives(["切换到Sky Book"], apps: apps) == ["切换到Sky Book", "切换到SkyBook"])
    #expect(Transcript.alternatives(["启动A BC"], apps: ["ABC", "AB C"]) == ["启动A BC"])
    for phrase in ["输入Sky Book", "搜索paperplane", "打开Sky Book然后退出", "关闭paperplane", "打开PaperPlane!"] {
        #expect(Transcript.alternatives([phrase], apps: apps) == [phrase])
    }
}

@MainActor @Test func splitEnglishNameCanReachTheInstalledApp() async {
    let desk = FakeDesk(world())
    let flow = Flow(desk)
    flow.warm()
    for _ in 0..<12 where flow.apps.isEmpty { await Task.yield() }
    #expect(flow.apps.contains("Visual Studio Code"))
    flow.finish(["打开VisualStudio Code"])
    for _ in 0..<4 { await flow.job?.value }
    #expect(desk.done == ["open Visual Studio Code"])
}
