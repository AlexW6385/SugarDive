import Foundation
import Testing
@testable import Core

@MainActor private final class Navigator: Mind {
    var replies: [String]
    var calls: [String] = []
    var scenes: [Scene] = []
    init(_ replies: [String]) { self.replies = replies }
    func look(_ s: Scene) {}
    func think(_ s: Scene, _ words: String) async throws -> String {
        calls.append(words)
        scenes.append(s)
        guard !replies.isEmpty else { throw Problem.invalid }
        return replies.removeFirst()
    }
}

@MainActor private func drain(_ f: Flow) async {
    for _ in 0..<24 {
        await f.job?.value
        if f.needsConfirmation || [.idle, .asking].contains(f.phase) { break }
    }
}

@MainActor @Test func reobserveAndRecoverFromAnInertControl() async {
    let d = FakeDesk(world([Element(1, "AXButton", ["展厅"], box(0, 0)),
                            Element(2, "AXButton", ["展览"], box(100, 0))]))
    let f = Flow(d)
    let m = Navigator(["click 展厅", "click 展览", "click 油画", "done 油画目录"])
    f.mind = m
    d.onPerform = { desk in
        if desk.done.count == 2 {
            desk.world = world([Element(3, "AXButton", ["油画"], box(0, 0))])
            desk.world.snapshot.title = "分类"
        } else if desk.done.count == 3 {
            desk.world = world([])
            desk.world.snapshot.title = "油画目录"
        }
    }
    f.submit("帮我找到展览里的油画目录")
    await drain(f)
    #expect(d.done == ["press 1", "press 2", "press 3"])
    #expect(Set(m.calls).count == 1 && m.scenes.count == 3)
    #expect(m.scenes.dropFirst().first?.progress.joined().contains("无变化") == true)
    #expect(f.message.hasSuffix("✓"))
}

@MainActor @Test func navigationRefusesInventedEvidenceAndRepeatedActions() async {
    for answers in [["done 租车指南"], ["click 分享","click 分享"], ["key cmd+v"], ["type danger"]] {
        let d = FakeDesk(world())
        let f = Flow(d)
        let m = Navigator(answers)
        f.mind = m
        f.submit("任务 打开租车指南")
        await drain(f)
        #expect(f.phase == .idle && !f.message.hasSuffix("✓"))
        #expect(d.done.count == (answers.count == 2 ? 1 : 0))
    }
}

@MainActor @Test func planningStopsOnManualTakeover() async throws {
    let d = FakeDesk(world())
    d.slow = 0.1
    let f = Flow(d)
    f.mind = Navigator(["click 分享"])
    f.submit("任务 打开分享面板")
    await Task.yield()
    f.touched()
    try await Task.sleep(nanoseconds: 150_000_000)
    #expect(f.phase == .idle && d.done.isEmpty)
}

@Test func longScreenRetrievesTailAndExcludesPasswords() {
    var w = world((0..<100).map { Element($0, "AXButton", ["选项\($0)"], box(0, Double($0)*35)) })
    w.snapshot.elements.append(Element(101, "AXButton", ["明天的航班"], box(0, 4000)))
    w.snapshot.hidden = [Element(102, "AXSecureTextField", ["秘密"], box(0, 9000))]
    let scene = Scene(w, query: "帮我看看明天的航班")
    #expect(scene.targets.contains { $0.element.id == 101 })
    #expect(!scene.text.contains("秘密"))
}

@Test func noSchemeEscapesAndNoTerminalActionsInNavigation() throws {
    for value in ["javascript:alert(1)", "file:///etc/", "custom:invoke"] {
        #expect(throws: Problem.denied) { try Plan(Action(.web, text: value)).check() }
        #expect(throws: Problem.denied) { try Plan(Action(.type, text: value, submit: true)).check() }
    }
    let scene = Scene(world([Element(8, "AXButton", ["Map"], box(0,0))]), goal: "任务 去地图")
    for unsafe in ["key ", "type ", "scroll ", "search ", "go ", "open "] {
        #expect(!scene.grammar.contains(unsafe))
    }
    #expect(Plan(Action(.key, chord: Chord("delete", .command))).grave)
    #expect(!Plan(Action(.key, chord: Chord("return"))).grave && !Plan(Action(.press), Element(8, "AXButton", ["Send"], box(0,0))).grave)
    #expect(Plan(Action(.press), Element(8, "AXButton", ["Pay now"], box(0,0))).grave)
}

@MainActor @Test func dangerousGeneratedContinuationDoesNotAcquireAuthority() async {
    let d = FakeDesk(world())
    let f = Flow(d)
    f.mind = Navigator(["click 分享\nmore", "none"])
    f.submit("把这件事告诉别人吧")
    await drain(f)
    #expect(d.done == ["press 8"] && f.ticket == nil)
}

@MainActor @Test func canceledGoalCannotActOnResume() async {
    let d = FakeDesk(world())
    let f = Flow(d)
    f.mind = Navigator(["click 分享"])
    f.submit("任务 找到分享选项")
    f.submit("等一下")
    #expect(f.phase == .idle && f.message.contains("Paused"))
    f.submit("取消")
    await drain(f)
    #expect(d.done.isEmpty && f.phase == .idle)
}

@MainActor @Test func aMediaRequestUsesTheNamedSliderAndNeverVolume() async {
    let controls = [
        Element(1,"AXSlider",["Volume"],box(0,0)),
        Element(2,"AXSlider",["Playback position"],box(0,80)),
        Element(3,"AXStaticText",["0:30 / 2:30"],box(0,140),active:false)
    ]
    let d = FakeDesk(world(controls))
    let f = Flow(d)
    f.submit("快进到72%")
    await drain(f)
    #expect(d.done == ["slide 2 72%"])
}

@Test func aCategoryWithAVisibleDeeperMatchIsNotCompletion() {
    let g = Goal(request: "任务 找到展览里的水彩画")
    var w = world([Element(1,"AXButton",["水彩画"],box(0,0))])
    w.snapshot.title = "展览"
    #expect(g.evidence(w.snapshot, quote: "展览") == nil)
}

/// Intentionally ignores cancellation and returns an old result after the stop.
@MainActor private final class LateNavigator: Mind {
    var pending: CheckedContinuation<String, Never>?
    func look(_ s: Scene) {}
    func think(_ s: Scene, _ words: String) async throws -> String {
        await withCheckedContinuation { pending = $0 }
    }
}

@MainActor @Test func interruptionWithLateModelReplies() async {
    let d = FakeDesk(world())
    let f = Flow(d)
    let m = LateNavigator()
    f.mind = m
    var stopped = 0
    for i in 0..<20 {
        f.submit("任务 找到分享选项")
        for _ in 0..<1000 where m.pending == nil { await Task.yield() }
        guard m.pending != nil else { Issue.record("No pending request"); return }
        if i.isMultiple(of: 2) { f.touched() }
        else { f.hearing(["停止"], settled: true) }
        let late = m.pending
        m.pending = nil
        late?.resume(returning: "click 分享")
        await drain(f)
        if d.done.isEmpty && f.phase == .idle { stopped += 1 }
    }
    #expect(stopped == 20)
}

@MainActor @Test func resumeReobservesAndCompletesOnlyThePendingGoal() async {
    let d = FakeDesk(world())
    let f = Flow(d)
    f.mind = Navigator(["click 分享"])
    f.submit("任务 找到分享")
    f.submit("等一下")
    d.onPerform = { $0.world.snapshot.title = "分享" }
    f.submit("继续")
    await drain(f)
    #expect(f.message.hasSuffix("✓") && d.done == ["press 8"])
}

@Test func aFailedLoadAndCategorySuffixCannotBeProof() {
    var g = Goal(request: "任务 找到模拟考试成绩")
    let button = Element(1, "AXButton", ["成绩"], box(0, 0))
    var s = world([button]).snapshot
    let accepted = g.admit(Plan(Action(.press), button), in: s)
    #expect(accepted)
    s.title = "成绩"
    #expect(!g.reached(s) && g.evidence(s, quote: "成绩") == nil)
    s.title = "模拟考试成绩"
    #expect(g.reached(s))
    s.elements = [Element(2, "AXButton", ["网络错误，请重试"], box(0, 0))]
    #expect(!g.reached(s) && g.evidence(s, quote: s.title) == nil)
    let scene = Scene(World(s), goal: g.request)
    #expect(g.recovery(in: scene) != nil)
    #expect(g.recovery(in: scene) == nil)
}

@Test func theContainerIsNotTheRequestedObject() {
    var g = Goal(request: "task Show the route for the shuttle bus")
    let bus = Element(1, "AXButton", ["Shuttle bus"], box(0, 0))
    var s = world([bus]).snapshot
    let accepted = g.admit(Plan(Action(.press), bus), in: s)
    #expect(accepted)
    s.title = "Shuttle bus"
    s.elements = [Element(2, "AXButton", ["Route"], box(0, 0))]
    #expect(!g.reached(s) && g.evidence(s, quote: s.title) == nil)
}

@Test func staleBannerAfterRetryOnlyAllowsUniqueRequestedDestination() {
    var g = Goal(request: "任务 找到已归档的季度报告")
    let error = Element(1,"AXButton",["连接超时，请重新加载"],box(10,20))
    g.steps = 1
    let failed = Scene(world([error]), goal: g.request)
    let retried = g.recovery(in: failed)
    #expect(retried != nil && g.destinationAfterFailure(failed) == nil)
    let report = Element(2,"AXLink",["季度报告"],box(10,80))
    let stale = Element(3,"AXStaticText",["网络错误"],box(10,140),active:false)
    let loaded = Scene(world([report,stale]), goal:g.request)
    #expect(g.destinationAfterFailure(loaded) == "季度报告")
    let duplicate = Element(4,"AXLink",["季度报告"],box(10,240))
    #expect(g.destinationAfterFailure(Scene(world([report,stale,duplicate]), goal:g.request)) == nil)
}
