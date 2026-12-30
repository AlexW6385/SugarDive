import Core
import Foundation
import Inference

/// What the model answers to a list of requests, without doing anything. Every case has a made-up window.
@MainActor enum Steps {
    private struct Case: Decodable {
        struct Item: Decodable { let role: String, name: String, x: Double, y: Double, on: Bool? }
        let app: String, title: String, items: [Item], apps: [String]
        /// What was said, with the marks of earlier steps, and patterns of the first steps that are right.
        let asks: [[String]]
        let history: [String]?, question: Bool?, focus: Int?, exact: Bool?
    }
    static func run(_ file: String, _ engine: Engine) async -> Bool {
        guard let data = FileManager.default.contents(atPath: file),
            let list = try? JSONDecoder().decode([Case].self, from: data)
        else { print("cannot read \(file)"); return false }
        // Otherwise the app reads the real screen as soon as the model is there.
        engine.changed = {}
        engine.preloading = true
        let external = CommandLine.arguments.contains("--decision-pipe")
        let warm = CommandLine.arguments.contains("--warm-steps")
        if !external {
            engine.start()
            for _ in 0..<600 where engine.state != .ready { await Check.pause(0.1) }
        }
        var exactMiss = false
        var right = 0, all = 0, times = [Double]()
        for c in list {
            let window = c.items.enumerated().map { i, e in
                Element(i + 1, "AX" + e.role, [e.name], CGRect(x: e.x * 1200 - 40, y: e.y * 800 - 15, width: 80, height: 30),
                    active: e.role != "StaticText", state: e.on.map { $0 ? "1" : "0" } ?? "")
            }
            let apps = Index((c.apps + [c.app]).enumerated().map { Element(900 + $0, "app", [$1], state: "running", place: .app) })
            var shot = Snapshot(1, window)
            shot.title = c.title
            shot.focus = c.focus
            let world = World(shot, apps: apps, front: apps.elements.last)
            let history = c.history ?? []
            let before = Scene(world, limit: 26, past: history)
            if warm {
                let start = now()
                if external {
                    let input = before.decisionInput("", apps: c.apps + [c.app])
                    guard let json = try? JSONSerialization.data(withJSONObject: input) else { return false }
                    print("PRELOAD " + String(decoding: json, as: UTF8.self))
                    guard readLine() == "ready" else { return false }
                } else {
                    do { try await engine.benchmarkPreload(before) }
                    catch { print("Preload failed: \(error)"); return false }
                }
                print("PREFILL_MS \(Int((now() - start) * 1000))")
            } else if !external { engine.look(before) }
            for ask in c.asks {
                let start = now()
                let scene = Scene(world, limit: 26, past: history, query: ask[0], question: c.question ?? false)
                var answer: String
                if external {
                    let input = scene.decisionInput(ask[0], apps: c.apps + [c.app])
                    guard let json = try? JSONSerialization.data(withJSONObject: input) else { return false }
                    print("DECIDE " + String(decoding: json, as: UTF8.self))
                    guard let line = readLine() else { return false }
                    answer = line
                } else {
                    answer = (try? await engine.think(scene, ask[0])) ?? "failed"
                }
                times.append(now() - start)
                if warm && !external {
                    print("TOKENS \(engine.benchmarkTokens.cached) \(engine.benchmarkTokens.fresh)")
                }
                // Preserve the raw response for exact comparisons.
                let first = answer.split(separator: "\n").first.map(String.init) ?? ""
                if c.exact != true, let t = scene.targets.first(where: { first.hasSuffix(" " + $0.name) }) {
                    answer = answer.replacingOccurrences(of: t.name, with: t.element.label)
                }
                let suffix = c.exact == true ? "$" : "( x1)?(\\n|$)"
                let ok = ask.dropFirst().contains { answer.range(of: "^(\($0))\(suffix)", options: [.regularExpression, .caseInsensitive]) != nil }
                if c.exact == true && !ok { exactMiss = true }
                (right, all) = (right + (ok ? 1 : 0), all + 1)
                print("\(ok ? "ok  " : "MISS")「\(ask[0])」 → \(answer.replacingOccurrences(of: "\n", with: " / ")) (\(Int(times.last! * 1000)) ms)")
            }
        }
        times.sort()
        print("\(right) of \(all), median \(Int((times.dropFirst(times.count / 2).first ?? 0) * 1000)) ms")
        return !exactMiss && all > 0 && right * 10 >= all * 7
    }
}
