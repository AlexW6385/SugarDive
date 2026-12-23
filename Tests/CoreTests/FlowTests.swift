import Foundation
import Testing

@testable import Core

/// A Mac that does what the test says and writes down what it was told to do.
@MainActor final class FakeDesk: Desk {
    var world: World, done = [String](), echo = Echo.changed, looks = 0
    var failReview: Problem?, onPerform: (FakeDesk) -> Void = { _ in }, slow = 0.0
    /// The system never answers. How long an app takes to come up.
    var hangs = false, starting = 0.0, stuck = [CheckedContinuation<Void, Never>]()
    init(_ w: World) { world = w }
    func look(fresh: Bool, wide: Bool) async throws -> World {
        looks += 1
        if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
        var w = world
        w.snapshot.time = now()
        return w
    }
    func review(_ t: Ticket) async throws -> Plan {
        if let p = failReview {
            failReview = nil
            throw p
        }
        guard let id = t.plan.target?.id, t.plan.target?.role != "grid" else { return t.plan }
        guard world.get(id) == t.plan.target else { throw Problem.stale }
        return t.plan
    }
    func perform(_ t: Ticket, _ lock: Interlock) async throws {
        try lock.check(t.epoch)
        if hangs { await withCheckedContinuation { stuck.append($0) } }
        try lock.check(t.epoch)
        done.append(short(t.plan))
        onPerform(self)
    }
    func settle(_ t: Ticket) async -> Echo {
        if starting > 0 { try? await Task.sleep(nanoseconds: UInt64(starting * 1e9)) }
        return echo
    }
    func readText(_ w: World) async throws -> World? { nil }
}
@MainActor private func make(_ elements: [Element] = page) -> (Flow, FakeDesk) {
    let d = FakeDesk(world(elements))
    return (Flow(d), d)
}
extension Flow {
    @MainActor fileprivate func tell(_ q: String, spoken: Bool = true) async {
        submit(q, spoken: spoken)
        // Steps start each other, so wait until nothing new begins.
        for _ in 0..<12 {
            let current = job
            await current?.value
            await Task.yield()
        }
    }
}

@MainActor @Test func harmlessActionsRunAtOnce() async {
    let (f, d) = make()
    for q in ["下翻半页", "鼠标移到分享", "点搜索框", "打开 Safari", "右键项目"] { await f.tell(q) }
    #expect(d.done == ["scroll 0 1 50", "hover 8", "focus 4", "open Safari", "rightClick 11"])
    #expect(f.phase == .idle && f.ticket == nil)
}
@MainActor @Test func clicksWaitForAnAnswer() async {
    let (f, d) = make()
    await f.tell("点分享")
    #expect(f.ticket?.plan.words == "点击「分享」" && d.done.isEmpty)
    await f.tell("确定")
    #expect(d.done == ["press 8"])
    await f.tell("点评论")
    await f.tell("算了")
    #expect(f.ticket == nil && d.done == ["press 8"])
    await f.tell("确定")
    #expect(d.done == ["press 8"])
    f.direct = true
    await f.tell("点评论")
    #expect(d.done == ["press 8", "press 9"])
}
@MainActor @Test func followUpsKeepTheRequest() async {
    for (first, then, want) in [
        ("点收藏", "左边的", "press 6"), ("点收藏", "右边那个", "press 7"), ("点收藏", "第二个", "press 7"),
        ("点收藏", "2", "press 7"),
        ("点收藏", "选二", "press 7"), ("点收藏", "最后一个", "press 7"), ("点播放", "中间的", "press 14"),
        ("点播放", "最下面那个", "press 15"),
        ("点收藏", "点左边的", "press 6"), ("点收藏", "右边的收藏", "press 7"),
    ] {
        let (f, d) = make()
        await f.tell(first)
        #expect(f.choices.count >= 2, "\(first)")
        await f.tell(then)
        #expect(d.done == [want], "\(first) → \(then)")
    }
    for (first, then, want) in [
        ("点右边的收藏", "不，左边的", "press 6"), ("点右边的收藏", "左边的", "press 6"), ("点右边的收藏", "不是，左边的", "press 6"),
        ("点右边的收藏", "错了，左边", "press 6"), ("点右边的收藏", "另一个", "press 6"), ("点右边的收藏", "换一个", "press 6"),
        ("点右边的收藏", "不对，点分享", "press 8"), ("双击项目", "点分享", "press 8"), ("点第一个播放", "第三个", "press 15"),
        ("点第一个播放", "下面那个", "press 15"), ("点右边的收藏", "改成左边的", "press 6"), ("点右边的收藏", "应该是分享", "press 8"),
    ] {
        let (f, d) = make()
        await f.tell(first)
        #expect(f.ticket != nil && d.done.isEmpty, "\(first)")
        await f.tell(then)
        #expect(f.ticket.map { short($0.plan) } == want, "\(first) → \(then): \(f.message)")
        await f.tell("好")
        #expect(d.done == [want])
    }
}
@MainActor @Test func correctionsWithinOnePhrase() async {
    for (q, want) in [
        ("点右边的收藏，不，左边的", "press 6"), ("点右边不左边的收藏", "press 6"), ("点右边的收藏不对左边的", "press 6"),
        ("点分享不对点评论", "press 9"), ("点分享，不是，点评论", "press 9"),
    ] {
        let (f, _) = make()
        await f.tell(q)
        #expect(f.ticket.map { short($0.plan) } == want, "\(q): \(f.message)")
    }
    for q in ["不要点收藏", "别点分享", "点分享算了", "打开评论，算了", "取消", "点分享取消", "等下点分享"] {
        let (f, d) = make()
        await f.tell(q)
        #expect(f.ticket == nil && f.choices.isEmpty && d.done.isEmpty, "\(q)")
    }
}
@MainActor @Test func stepsRunInOrder() async {
    let (f, d) = make()
    f.direct = true
    await f.tell("点分享然后点评论，再点右边的收藏")
    #expect(d.done == ["press 8", "press 9", "press 7"])
    let (g, e) = make()
    await g.tell("点搜索框然后输入猫然后回车")
    #expect(e.done == ["focus 4"])
    #expect(g.ticket.map { short($0.plan) } == "type 4 猫 ↩")
    await g.tell("确定")
    #expect(e.done == ["focus 4", "type 4 猫 ↩"])
    // Text that sounds like steps is still text.
    let (h, i) = make()
    await h.tell("在搜索框输入先吃饭然后睡觉")
    #expect(i.done == ["type 4 先吃饭然后睡觉"])
}
@MainActor @Test func stepsNeedNoWordBetweenThem() async {
    for (q, did, asks): (String, [String], String?) in [
        ("打开 Chrome 搜索天气", ["open Google Chrome", "type 4 天气 ↩"], nil),
        ("点搜索框输入猫", ["focus 4", "type 4 猫"], nil),
        ("打开 Chrome 新建标签页搜索天气", ["open Google Chrome", "press New Tab", "type 4 天气 ↩"], nil),
        ("打开微信点分享", ["open 微信"], "press 8"),
    ] {
        let (f, d) = make()
        await f.tell(q)
        #expect(d.done == did && f.ticket.map { short($0.plan) } == asks, "\(q): \(d.done) \(f.message)")
    }
    // The beginning must make sense by itself, and so must the rest.
    for q in ["点删除账户", "打开搜索设置", "点击按钮", "点击链接", "点第二个按钮"] {
        let (f, d) = make()
        await f.tell(q)
        #expect(f.ticket == nil && d.done.isEmpty, "\(q): \(f.message)")
    }
}
@MainActor @Test func aStepAfterAPauseWaitsForTheFirst() async {
    let (f, d) = make()
    await f.tell("点分享")
    // The pause after a comma ends the phrase. What follows must not replace the open question.
    await f.tell("然后点评论")
    #expect(f.ticket.map { short($0.plan) } == "press 8" && f.message == "点击「分享」，然后点评论")
    await f.tell("再点右边的收藏")
    #expect(f.message == "点击「分享」，然后点评论，然后点右边的收藏")
    for _ in 0..<3 { await f.tell("确定") }
    #expect(d.done == ["press 8", "press 9", "press 7"])
    // Without an open question it is a request like any other.
    await f.tell("然后点评论")
    #expect(f.ticket.map { short($0.plan) } == "press 9")
}
@MainActor @Test func aStepWithoutAnyResponseStopsTheRest() async {
    let (f, d) = make()
    f.direct = true
    d.echo = .silent
    await f.tell("点分享然后点评论")
    #expect(d.done == ["press 8"] && f.message.contains("没看到窗口有反应"))
}
@MainActor @Test func aHangingStepDoesNotMakeItDeaf() async throws {
    let (f, d) = make()
    d.hangs = true
    f.submit("往下滚")
    for _ in 0..<500 where f.phase != .executing { try await Task.sleep(nanoseconds: 2_000_000) }
    f.submit("打开 Safari")
    #expect(f.phase == .executing && d.done.isEmpty)
    f.tick(now() + 9)
    #expect(f.phase == .executing)
    d.hangs = false
    f.tick(now() + 11)
    for _ in 0..<5 {
        await f.job?.value
        await Task.yield()
    }
    #expect(d.done == ["open Safari"] && f.phase == .idle)
    // The answer comes after all. By then nobody wants it any more.
    for c in d.stuck { c.resume() }
    try await Task.sleep(nanoseconds: 20_000_000)
    #expect(d.done == ["open Safari"])
}
@MainActor @Test func theNextPhraseWaitsForAnAppThatComesUp() async throws {
    let (f, d) = make()
    d.starting = 0.3
    f.submit("打开 Safari")
    for _ in 0..<500 where f.phase != .verifying { try await Task.sleep(nanoseconds: 2_000_000) }
    #expect(f.message == "正在打开「Safari」…")
    f.submit("往下滚")
    #expect(d.done == ["open Safari"])
    for _ in 0..<400 where d.done.count < 2 || f.phase != .idle {
        try await Task.sleep(nanoseconds: 5_000_000)
    }
    #expect(d.done == ["open Safari", "scroll 0 1 85"])
    // One that never appears is not waited for.
    d.starting = 60
    f.submit("打开微信")
    for _ in 0..<500 where f.phase != .verifying { try await Task.sleep(nanoseconds: 2_000_000) }
    f.submit("往上滚")
    f.tick(now() + 4)
    for _ in 0..<400 where d.done.count < 4 { try await Task.sleep(nanoseconds: 5_000_000) }
    #expect(d.done.suffix(2) == ["open 微信", "scroll 0 -1 85"])
}
@MainActor @Test func aPasswordOnlyLeavesTheApps() async {
    let (f, d) = make([])
    d.world.snapshot.secret = true
    await f.tell("点分享")
    #expect(d.done.isEmpty && f.message.contains("密码"))
    await f.tell("往下滚")
    #expect(d.done.isEmpty && f.message.contains("密码"))
    await f.tell("打开 Safari")
    #expect(d.done == ["open Safari"])
}
@MainActor @Test func laterStepsWaitForTheirTarget() async {
    let (f, d) = make()
    f.direct = true
    d.onPerform = { d in
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            d.world = world(page + [Element(99, "AXButton", ["完成"], box(500, 700))])
        }
    }
    await f.tell("点分享然后点完成")
    #expect(d.done == ["press 8", "press 99"])
}
@MainActor @Test func graveStepsNeedAHand() async {
    let (f, d) = make([
        Element(1, "AXButton", ["Delete"], box(10, 10)), Element(2, "AXButton", ["Undelete"], box(10, 90)),
    ])
    f.direct = true
    await f.tell("点删除")
    #expect(f.ticket != nil && d.done.isEmpty)
    await f.tell("确定")
    #expect(d.done.isEmpty)
    f.confirm()
    await f.job?.value
    #expect(d.done == ["press 1"])
    await f.tell("点 undelete")
    #expect(d.done == ["press 1", "press 2"])
}
@MainActor @Test func guessesAreAsked() async {
    let (f, d) = make([
        Element(1, "AXButton", ["注销账户"], box(10, 10)), Element(2, "AXButton", ["蓝牙"], box(10, 90)),
    ])
    f.direct = true
    await f.tell("点那个南牙")
    #expect(f.ticket?.plan.sure == false && f.message == "是点击「蓝牙」吗？" && d.done.isEmpty)
    // After a no the same guess is not made again.
    await f.tell("不对")
    await f.tell("点那个南牙")
    #expect(f.ticket == nil && f.message.hasPrefix("没找到「南牙」"))
    await f.tell("点注销账号")
    #expect(f.message == "是点击「注销账户」吗？这一步不好撤回，请用鼠标或回车确认")
    f.confirm()
    await f.job?.value
    #expect(d.done == ["press 1 ?"])
    await f.tell("点那个南牙")
    await f.tell("对")
    #expect(d.done == ["press 1 ?", "press 2 ?"])
}
@MainActor @Test func oldAnswersNeverRun() async {
    let (f, d) = make()
    d.slow = 0.05
    f.submit("点右边的收藏")
    let first = f.job
    f.submit("点左边的收藏")
    await first?.value
    await f.job?.value
    #expect(f.ticket.map { short($0.plan) } == "press 6")
    f.confirm()
    f.confirm()
    await f.job?.value
    #expect(d.done == ["press 6"])
}
@MainActor @Test func aTargetThatMovedIsFoundAgain() async {
    let (f, d) = make()
    await f.tell("点分享")
    var moved = page
    moved[7].rect.origin.y += 40
    d.world = world(moved)
    await f.tell("确定")
    #expect(d.done.isEmpty && f.ticket?.plan.target?.rect.minY == 340)
    await f.tell("确定")
    #expect(d.done == ["press 8"])
}
@MainActor @Test func problemsDoNotEndListening() async {
    let (f, d) = make()
    var slept = 0
    f.sleep = { slept += 1 }
    await f.tell("点不存在的按钮")
    d.failReview = .denied
    await f.tell("下翻半页")
    f.frontChanged()
    f.touched()
    await f.tell("点分享")
    f.touched()
    await f.tell("点分享")
    await f.tell("停止")
    #expect(slept == 0 && f.phase == .idle)
    await f.tell("停止")
    #expect(slept == 1)
    await f.tell("停止听写")
    #expect(slept == 2)
}
@MainActor @Test func numbersAndGrid() async {
    let (f, d) = make()
    await f.tell("显示编号")
    #expect(f.choices.count == page.filter(\.active).count)
    let i = f.choices.firstIndex { $0.target?.id == 8 }!
    await f.tell("\(i + 1)")
    #expect(d.done == ["press 8"])
    await f.tell("网格")
    for n in ["5", "第五个", "五"] { await f.tell(n) }
    #expect(d.done.count == 2 && f.phase == .idle)
}
@MainActor @Test func theClockStartsWithEachRequest() async {
    // The very first request, long after the start, while the window takes its time.
    let (f, d) = make()
    d.slow = 0.05
    for q in ["显示编号", "网格", "点分享"] {
        f.submit(q, spoken: true)
        f.tick(now() + 5)
        await f.job?.value
        #expect(f.phase == (q == "点分享" ? .preview : .asking), "\(q): \(f.message)")
        await f.tell("取消")
    }
}
@MainActor @Test func aQuestionStaysOpenWhilePeopleTalk() async {
    let (f, d) = make()
    await f.tell("点分享")
    for q in ["今天晚上吃什么", "哈哈哈", "然后呢", "我觉得这个不错"] {
        await f.tell(q)
        #expect(f.ticket.map { short($0.plan) } == "press 8" && f.message == "点击「分享」", "\(q): \(f.message)")
    }
    await f.tell("确定")
    #expect(d.done == ["press 8"])
    await f.tell("点收藏")
    await f.tell("今天天气真好")
    #expect(f.choices.count == 2)
    await f.tell("左边的")
    #expect(d.done == ["press 8", "press 6"])
    // Another request replaces the question, also when its name is not here.
    await f.tell("点分享")
    await f.tell("点删除账户")
    #expect(f.ticket == nil && f.message.contains("删除账户"))
    await f.tell("确定")
    #expect(f.message == "现在没有要确认的")
}
@MainActor @Test func aNoiseIsNoAnswer() async {
    let (f, d) = make()
    f.warm()
    for _ in 0..<5 { await Task.yield() }
    var ended = false
    f.phraseEnded = { ended = true }
    // What the recognizer makes of a chair or of typing.
    f.hearing(["嗯", "滚", "是", "对"], settled: true, at: 100)
    f.tick(103)
    #expect(!ended && f.heard.isEmpty && f.message.isEmpty)
    // It also comes right before what somebody says, and must not cut that off.
    f.hearing(["嗯"], at: 104)
    f.hearing(["嗯点分享"], at: 104.4)
    f.finish()
    await f.job?.value
    #expect(f.ticket.map { short($0.plan) } == "press 8")
    f.hearing(["嗯嗯"], settled: true, at: now())
    f.tick(now() + 2)
    #expect(f.ticket != nil && d.done.isEmpty)
    // 好的 from the other end of the room does not count, from the person it does.
    f.faint = { true }
    await f.tell("好的")
    #expect(f.ticket != nil && d.done.isEmpty)
    f.faint = { false }
    await f.tell("好的")
    #expect(d.done == ["press 8"])
}
@MainActor @Test func repeating() async {
    let (f, d) = make()
    await f.tell("下翻半页")
    await f.tell("再来一次")
    await f.tell("继续")
    #expect(d.done == Array(repeating: "scroll 0 1 50", count: 3))
}
@MainActor @Test func phrasesEndEarlyWhenComplete() async {
    func time(_ parts: [String], noise: Bool = false) async -> Double {
        let (f, _) = make()
        f.warm()
        for _ in 0..<5 { await Task.yield() }
        var ended = -1.0
        var t = 100.0
        f.phraseEnded = { ended = t }
        for p in parts {
            f.voice(at: t)
            f.hearing([p], at: t + 0.15)
            t += 0.3
        }
        let last = t - 0.3
        while ended < 0 {
            if noise { f.voice(at: t) }
            f.tick(t)
            t += 0.02
        }
        return ended - last
    }
    #expect(await time(["下翻", "下翻半页"]) < 0.4)
    #expect(await time(["点", "点分享"]) < 0.4)
    #expect(await time(["点", "点右边的"]) > 0.7)
    #expect(await time(["输入", "输入你好"]) > 0.8)
    // The transcript lags behind the voice, so a word that is still being spoken must not be cut off.
    #expect(await time(["点", "点分享"], noise: true) > 0.9)
    #expect(await time(["点", "点分享"], noise: true) < 1.3)
    // A verb alone needs a name, even where it is a command as well, as 打开 and 退出 are.
    for verb in ["打开", "请打开", "退出", "关闭", "切换到", "搜索", "输入", "双击"] {
        #expect(await time([verb]) > 0.7, "\(verb)")
        #expect(await time([verb], noise: true) > 1.4, "\(verb)")
    }
}
@MainActor @Test func aFinalTranscriptEndsThePhraseSooner() async {
    let (f, _) = make()
    f.warm()
    for _ in 0..<5 { await Task.yield() }
    var ended = 0.0
    var t = 100.0
    f.phraseEnded = { ended = t }
    f.voice(at: t)
    f.hearing(["点分享"], settled: true, at: t + 0.19)
    while ended == 0, t < 101 {
        t += 0.02
        f.tick(t)
    }
    #expect(ended - 100 < 0.23)
}
@MainActor @Test func theScreenChoosesBetweenTranscripts() async {
    let (f, _) = make()
    f.warm()
    for _ in 0..<5 { await Task.yield() }
    f.finish(["点分想", "点芬香", "点分享"])
    await f.job?.value
    #expect(f.ticket.map { short($0.plan) } == "press 8")
}
@MainActor @Test func conversationNearbyIsIgnored() async {
    let (f, d) = make()
    await f.tell("今天晚上我们去哪里吃饭比较好呢")
    #expect(f.ticket == nil && d.done.isEmpty && f.message.hasPrefix("没听懂"))
    // Typed text is always meant for us.
    await f.tell("今天晚上我们去哪里吃饭比较好呢", spoken: false)
    #expect(!f.message.hasPrefix("没听懂"))
}
@MainActor @Test func confirmingTwiceRunsOnce() async {
    let (f, d) = make()
    await f.tell("点分享")
    f.confirm()
    f.confirm()
    f.submit("确定", spoken: true)
    await f.job?.value
    #expect(d.done == ["press 8"] && f.message == "点击「分享」 ✓")
}
