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
        if [.preview, .idle, .asking].contains(f.phase) { break }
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
    #expect(Set(m.calls).count == 1 && m.scenes.count == 4)
    #expect(m.scenes.dropFirst().first?.text.contains("无变化") == true)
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
