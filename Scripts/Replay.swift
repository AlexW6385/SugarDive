import Foundation
import Core
import Inference

struct Case: Decodable {
    let goal: String, start: String, pages: [String: [String]], expect: String
}

/// A read-only application graph. The evaluator's expected title never enters the desk.
@MainActor final class Graph: Desk {
    var title: String
    let pages: [String: [String]]
    var moves = [String]()
    init(_ title: String, _ pages: [String: [String]]) { self.title = title; self.pages = pages }
    func look(fresh: Bool, wide: Bool) async throws -> World {
        let buttons = (pages[title] ?? ["返回"]).enumerated().map { i, name in
            Element(i+1, "AXButton", [name], CGRect(x: 40, y: 50 + i*60, width: 240, height: 36))
        }
        var s = Snapshot(1, buttons)
        s.title = title
        return World(s, front: Element(1000, "app", ["Atlas"], place: .app))
    }
    func review(_ t: Ticket) async throws -> Plan {
        guard t.snapshot.title == title, t.plan.action.op == .press,
              pages[title]?.contains(t.plan.target?.label ?? "") == true else { throw Problem.denied }
        return t.plan
    }
    func perform(_ t: Ticket, _ lock: Interlock) async throws {
        try lock.check(t.epoch)
        title = t.plan.target!.label
        moves.append(title)
    }
    func settle(_ t: Ticket) async -> Echo { .changed }
    func readText(_ w: World) async throws -> World? { nil }
}

@main enum Replay {
    @MainActor static func main() async throws {
        setvbuf(stdout, nil, _IONBF, 0)
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let engine = Engine()
        engine.note = { print($0) }
        engine.start()
        defer { engine.stop() }
        while engine.state == .loading { try await Task.sleep(nanoseconds: 100_000_000) }
        guard engine.state == .ready else { throw Problem.unavailable }
        var hit = 0, claimed = 0, falseClaims = 0
        for item in cases {
            let graph = Graph(item.start, item.pages)
            let flow = Flow(graph)
            flow.mind = engine
            let start = now()
            flow.submit(item.goal)
            let timer = Task {
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 50_000_000)
                    flow.tick()
                }
            }
            for _ in 0..<40 {
                let pending = flow.job
                await pending?.value
                await Task.yield()
                if flow.job == pending && [.idle, .preview, .asking].contains(flow.phase) { break }
            }
            timer.cancel()
            let correct = graph.title == item.expect
            let checked = flow.message.hasSuffix("✓")
            if correct { hit += 1 }
            if checked { claimed += 1; if !correct { falseClaims += 1 } }
            print("RESULT ok=\(correct) checked=\(checked) ms=\(Int((now()-start)*1000)) path=\(graph.moves) status=\(flow.message)")
            flow.cancel()
        }
        print("arrived=\(hit)/\(cases.count) false=\(falseClaims)/\(claimed)")
    }
}
