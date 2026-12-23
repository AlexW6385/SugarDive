import Core
import Foundation

/// Puts the spoken requests of Tests/requests.json to everything between the words and the action, on screens
/// that are written down. The real screen is never touched.
struct Requests: Decodable {
    struct Screen: Decodable { let app: String, title: String, focus: String?, items: [[String]] }
    struct Request: Decodable { let on: String, words: String, accept: [String], kind: String, set: String }
    let apps: [String], scenes: [String: Screen], requests: [Request]

    private static let roles = [
        "button": "AXButton", "link": "AXLink", "field": "AXTextField", "tab": "AXTab", "row": "AXRow",
        "text": "AXStaticText", "toggle": "AXCheckBox", "slider": "AXSlider",
    ]
    /// The names of the system come from the Mac, so that translations work as they do in use.
    func world(_ key: String, _ names: Names) -> World {
        let s = scenes[key]!
        let items = s.items.enumerated().map { i, item in
            Element(
                i + 1, Requests.roles[item[0]] ?? "AXButton", [item[1]],
                CGRect(x: 20 + Double(i % 6) * 190, y: 20 + Double(i / 6) * 50, width: 170, height: 28),
                active: item[0] != "text", state: item[0] == "toggle" ? "0" : "")
        }
        var shot = Snapshot(1, items, focus: items.first { $0.kind == .field && $0.label == s.focus }?.id)
        shot.title = s.title
        let list = apps.enumerated().map {
            Element(50_000 + $0, "app", [$1], state: "running", place: .app)
        }
        return World(shot, apps: Index(list, names), names: names, front: list.first { $0.label == s.app })
    }
    /// The same short form in which the accepted answers are written.
    static func short(_ p: Plan, _ w: World) -> String {
        func name(_ e: Element?) -> String {
            guard let e else { return "" }
            let same = w.snapshot.elements.filter { $0.label == e.label }
            let n = (same.firstIndex { $0.id == e.id } ?? 0) + 1
            return e.label + (n > 1 ? "#\(n)" : "")
        }
        let a = p.action
        switch a.op {
        case .press, .focus, .hover: return "click:" + name(p.target)
        case .doubleClick: return "double:" + name(p.target)
        case .rightClick: return "right:" + name(p.target)
        case .drag: return "drag:\(name(p.target))>\(name(p.to))"
        case .open, .quit, .hide: return "\(a.op.rawValue):" + name(p.target)
        case .type: return (a.submit ? "search:" : "type:") + a.text!
        case .web: return (Plan.address(a.text!) == nil ? "search:" : "go:") + a.text!
        case .slide: return "slide:" + a.text!
        case .key: return "key:" + a.chord!.symbol
        case .scroll:
            let s = a.scroll!
            if s.percent == 0 {
                return "scroll:" + (s.y > 0 ? "bottom" : s.y < 0 ? "top" : s.x > 0 ? "right" : "left")
            }
            return "scroll:" + (s.y > 0 ? "down" : s.y < 0 ? "up" : s.x > 0 ? "right" : "left")
        }
    }
    static func right(_ got: String, _ accept: [String]) -> Bool {
        func plain(_ s: String) -> String {
            s.lowercased().filter { $0.isLetter || $0.isNumber || "+-*/%:.".contains($0) }
                .replacingOccurrences(
                    of: "googlechrome", with: "chrome")
        }
        let (do_, what) = split(got)
        return accept.contains { one in
            let (a, v) = split(one)
            switch a {
            case "command":
                return do_ == "key"
                    && Command.all.contains { $0.names.contains(v) && $0.chord.symbol == what }
            case "key" where do_ == "key":
                return v == "回车" ? what == "↩" : Chord(written: v)?.symbol == what
            case "calc": return ["type", "search"].contains(do_) && plain(what) == plain(v)
            case "type" where do_ == "search" && v.first?.isNumber == true: return plain(what) == plain(v)
            case "none", "ask", "help": return ["none", "say", "ask"].contains(do_)
            default:
                guard a == do_ else { return false }
                return v.isEmpty
                    || (v.first == "~"
                        ? plain(what).contains(plain(String(v.dropFirst()))) : plain(what) == plain(v))
            }
        }
    }
    private static func split(_ s: String) -> (String, String) {
        let i = s.firstIndex(of: ":") ?? s.endIndex
        return (String(s[..<i]), i == s.endIndex ? "" : String(s[s.index(after: i)...]))
    }
}

/// Shows one written screen and notes what it was told to do.
@MainActor final class Paper: Desk {
    var world: World, done = [Plan]()
    init(_ w: World) { world = w }
    func look(fresh: Bool, wide: Bool) async throws -> World {
        var w = world
        w.snapshot.time = now()
        return w
    }
    func review(_ t: Ticket) async throws -> Plan { t.plan }
    func perform(_ t: Ticket, _ lock: Interlock) async throws { done.append(t.plan) }
    func settle(_ t: Ticket) async -> Echo { .changed }
    func readText(_ w: World) async throws -> World? { nil }
}

extension Check {
    /// The first step counts. Clicks that ask first count as well, because the question names the step.
    static func requests(_ s: Session, _ path: String) async -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
            let list = try? JSONDecoder().decode(Requests.self, from: data)
        else {
            print("cannot read \(path)")
            return false
        }
        guard await ready(s) else { return false }
        let names = (try? await s.hands.look(fresh: true, wide: false))?.names ?? Names()
        var asked = 0
        var answer = ""
        s.engine.note = {
            guard $0.hasPrefix("model 「") else { return }
            asked += 1
            if asked == 1 { answer = $0.components(separatedBy: "→ ").dropFirst().joined(separator: "→ ") }
        }
        var score = [String: (right: Int, all: Int)]()
        var times = [Double]()
        var quick = [Double]()
        for r in list.requests {
            let desk = Paper(list.world(r.on, names))
            let flow = Flow(desk)
            flow.mind = s.engine
            flow.direct = true
            // The screen is read before somebody speaks.
            flow.warm()
            for _ in 0..<400 {
                await pause(0.02)
                if !s.engine.busy, !flow.labels.isEmpty { break }
            }
            asked = 0
            let start = now()
            flow.submit(r.words, spoken: true)
            for _ in 0..<2000 {
                if !desk.done.isEmpty || flow.ticket != nil
                    || ![.planning, .executing, .verifying].contains(flow.phase)
                {
                    break
                }
                await pause(0.005)
            }
            let ms = (now() - start) * 1000
            if asked > 0 { times.append(ms) } else { quick.append(ms) }
            let plan = desk.done.first ?? flow.ticket?.plan
            let got =
                plan.map { Requests.short($0, desk.world) }
                ?? (flow.choices.isEmpty ? "say:" + flow.message : "ask")
            flow.cancel()
            let ok = Requests.right(got, r.accept)
            for key in [r.set, "\(r.set) \(r.kind)"] {
                let old = score[key] ?? (0, 0)
                score[key] = (old.right + (ok ? 1 : 0), old.all + 1)
            }
            print(
                "\(ok ? "ok  " : "MISS") \(r.set) \(r.on) \(asked > 0 ? "model" : "plain") \(Int(ms)) ms 「\(r.words)」 → \(got)"
                    + (ok
                        ? ""
                        : "   wants \(r.accept.prefix(4).joined(separator: " | "))"
                            + (asked > 0
                                ? "   model \(answer.replacingOccurrences(of: "\n", with: " / "))" : ""))
            )
        }
        for (k, v) in score.sorted(by: { $0.key < $1.key }) { print("score \(k) \(v.right)/\(v.all)") }
        for (name, t) in [("model", times.sorted()), ("plain", quick.sorted())] where !t.isEmpty {
            print(
                "time \(name) n=\(t.count) p50=\(Int(t[t.count / 2])) p95=\(Int(t[t.count * 95 / 100])) max=\(Int(t.last!)) ms"
            )
        }
        return true
    }
    /// Waits until the model can answer.
    static func ready(_ s: Session) async -> Bool {
        s.engine.note = { print($0) }
        s.engine.start()
        for _ in 0..<600 where s.engine.state == .loading { await pause(0.1) }
        print("model \(s.engine.state)")
        return s.engine.state == .ready
    }
}
