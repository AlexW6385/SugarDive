import CoreGraphics
import Testing

@testable import Core
@testable import Inference

@Test func correction() throws {
    for late in [true, false] {
        var gate = Gate()
        var commits = [Int]()
        let s = Scene(50, seed: 42).snapshot
        for _ in 0..<7 { gate.revoke(.planning) }
        let a = Local.decide("点右边的收藏", s)
        let b = Local.decide("点左边的收藏", s)
        gate.revoke(.planning)
        for epoch in late ? [8, 7] : [7, 8] {
            if let ticket = try? gate.offer(epoch == 7 ? a : b, s, epoch) {
                try gate.claim(ticket, s, confirmed: true, at: 0.34)
                commits.append(ticket.action.target!)
                gate.sent()
                gate.finish(ticket.action.op, verified: true)
            }
        }
        #expect(commits == [s.elements.min { $0.center.x < $1.center.x }!.id])
    }
}
@Test func reject() throws {
    for raw in [
        #"{"op":"press","target":2,"shell":"ls"}"#, #"{"op":"press","target":1,"target":2}"#,
        #"{"op":"scroll","target":1,"amount":9999}"#, #"{"op":"key","target":1,"text":"cmd+q"}"#,
        #"{"op":"typeText","target":1,"text":"a\nb"}"#, "null", "[]", "{}",
    ] {
        #expect(throws: (any Error).self) { try Action.parse(raw) }
    }
    let s = Scene(0, seed: 42).snapshot
    var g = Gate()
    let heard = [g.hear(1, 1), g.hear(1, 1), g.hear(0, 2)]
    #expect(heard == [true, false, false])
    g.revoke(.planning)
    let t = try g.offer(Local.decide("点收藏", s), s, g.epoch)
    #expect(throws: Problem.self) { try g.claim(t, s, confirmed: false, auto: true, at: 1) }
    for i in 0..<7 {
        var changed = s
        switch i {
        case 0: changed.window += 1
        case 1: changed.focus = 1
        case 2: changed.version += 1
        case 3: changed.display += 1
        case 4: changed.elements = []
        case 5: changed.elements.indices.forEach { changed.elements[$0].enabled = false }
        default: changed.pid += 1
        }
        #expect(throws: Problem.self) { try g.claim(t, changed, confirmed: true, at: 1) }
    }
    try g.claim(t, s, confirmed: true, at: 1)
    #expect(throws: Problem.self) { try g.claim(t, s, confirmed: true, at: 1) }
    g.sent()
    g.finish(.press, verified: false)
    #expect(g.phase == .clarifying && g.history.isEmpty)
}
@Test func coordinates() {
    for scale in [1.0, 1.5, 2.0] {
        let frame = CGRect(x: -200, y: 100, width: 600 / scale, height: 400 / scale)
        let r = visionRect(CGRect(x: 0, y: 0, width: 0.1, height: 0.5), in: frame)
        #expect(r.minX == -200 && r.maxY == frame.maxY)
    }
}
@Test func synthetic() throws {
    for i in 0..<60 {
        let c = Scene(i, seed: 42)
        let s = c.snapshot
        let a = Local.decide(c.goal, s)
        try a.validate(s)
        #expect((a.op == .ask) == (40..<50).contains(i))
        #expect(try Action.parse(a.json) == a)
    }
}
@Test func dragInterruption() throws {
    for interrupt in 0...25 {
        var held = false
        var count = 0
        var ups = 0
        do {
            try Trajectory.drag(
                from: .zero, to: CGPoint(x: 200, y: 40),
                check: {
                    if count == interrupt { throw Problem.stale }
                },
                post: { _, _ in
                    held = true
                    count += 1
                },
                release: { _ in
                    held = false
                    ups += 1
                })
        } catch Problem.stale {}
        #expect(!held)
        #expect(count == interrupt)
        #expect(ups == (interrupt == 0 ? 0 : 1))
    }
}
@Test func switches() throws {
    var g = Gate()
    let s = Scene(0, seed: 42).snapshot
    var old = [Ticket]()
    for _ in ["A", "D", "A"] {
        g.revoke(.paused)
        g.revoke(.planning)
        let current = try g.offer(Local.decide("点收藏", s), s, g.epoch)
        for t in old { #expect(throws: Problem.self) { try g.claim(t, s, confirmed: true, at: 0.4) } }
        old.append(current)
    }
    try g.claim(old.last!, s, confirmed: true, at: 0.4)
}
@Test func padding() throws {
    for turn in 0...3 {
        let m = Mapping(
            source: CGRect(x: -260, y: 60, width: 400, height: 200),
            content: CGRect(x: 50, y: 100, width: 600, height: 300), turns: turn)
        #expect(try m.quartz(CGPoint(x: 350, y: 250)) == CGPoint(x: -60, y: 160))
        #expect(throws: Problem.self) { try m.quartz(.zero) }
    }
}
@Test func securityBoundaries() throws {
    var s = Scene(20, seed: 42).snapshot
    let id = s.focus!
    let a = Action(.typeText, id, text: "正文")
    try a.validate(s)
    s.focus = nil
    #expect(throws: Problem.self) { try a.validate(s) }
    s.focus = id
    let i = s.elements.firstIndex { $0.id == id }!
    s.elements[i].role = "AXSecureTextField"
    #expect(throws: Problem.self) { try a.validate(s) }
    s.elements[i].role = "text"
    s.elements[i].rect.origin.x = -1000
    #expect(throws: Problem.self) { try a.validate(s) }
    #expect(throws: Problem.self) { try Action(.press, 99999).validate(s) }
}

@Test func parameterChoices() throws {
    for i in 20..<40 {
        let scene = Scene(i, seed: 42)
        let s = scene.snapshot
        let options = Engine.parameterChoices(scene.goal, s, candidates: s.elements)
        #expect(options.values.contains(Local.decide(scene.goal, s)))
        for a in options.values { try a.validate(s) }
    }
}
