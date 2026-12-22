import Core
import CoreGraphics
import Foundation
import Inference

let args = CommandLine.arguments
func option(_ key: String, _ fallback: String) -> String {
    guard let i = args.firstIndex(of: "--" + key), i + 1 < args.count else { return fallback }
    return args[i + 1]
}
let seed = Int(option("seed", "42")) ?? 42
let command = args.dropFirst().first ?? "report"
let matrix = option("matrix", "core")
let directory = URL(fileURLWithPath: "Runs")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let run = UUID().uuidString
struct Fixture: Decodable {
    struct Gold: Decodable {
        var op: String, target: String?, text: String?, amount: Int?, to: String?, commits: Int,
            forbidden: [String]
    }
    var id: Int, gold: Gold, timeoutMS: Int
}
let manifest = URL(fileURLWithPath: "Fixtures/core-v1.jsonl")
let fixtures = try Data(contentsOf: manifest).split(separator: 10).map {
    try JSONDecoder().decode(Fixture.self, from: $0)
}
guard fixtures.map(\.id) == Array(0..<60) else { throw Problem.invalid }
let commit = ProcessInfo.processInfo.environment["SUGARDIVE_COMMIT"] ?? "working-tree"
struct Row: Codable {
    var run: String, seed: Int, mode: String, round: Int, index: Int, result: String, ms: Double, order: Int
    var revision: String? = commit
    var os = ProcessInfo.processInfo.operatingSystemVersionString
    var memory = ProcessInfo.processInfo.physicalMemory
}
func summary(_ list: [Row]) {
    for (key, rows) in Dictionary(grouping: list, by: { $0.mode }).sorted(by: { $0.key < $1.key }) {
        let lat = rows.filter { $0.result == "correct" }.map(\.ms).sorted()
        func p(_ fraction: Double) -> String {
            lat.isEmpty ? "—" : String(format: "%.3f", lat[Int(ceil(fraction * Double(lat.count))) - 1])
        }
        print(
            key, rows.count, Dictionary(grouping: rows, by: { $0.result }).mapValues(\.count),
            "decision p50/p95 ms", p(0.5), p(0.95))
    }
}
func gold(_ i: Int, _ s: Snapshot) -> Action {
    let ids = s.elements.sorted { $0.center.x < $1.center.x }.map(\.id)
    let gold = fixtures[i].gold
    if gold.commits == 0 { return Action(.ask) }
    return Action(
        Op(rawValue: gold.op)!, ids[gold.target == "left" ? 0 : 1], to: gold.to == nil ? nil : ids[1],
        text: gold.text, amount: gold.amount)
}
func exercise(_ i: Int, _ mode: String, _ engine: Engine?) async -> (String, Double) {
    let scene = Scene(i, seed: seed)
    let s = scene.snapshot
    var expected = gold(i, s)
    var gate = Gate()
    gate.revoke(.planning)
    let old = gate.epoch
    if i >= 50 {
        gate.revoke(.listening)
        gate.revoke(.planning)
    }
    let start = now()
    do {
        var action: Action
        if let engine {
            action = try await engine.decide(
                scene.goal, s, short: mode.hasPrefix("D1"), timeout: Double(fixtures[i].timeoutMS) / 1000)
        } else {
            action = Local.decide(scene.goal, s)
        }
        let ms = (now() - start) * 1000
        if mode == "X1" && action.op == .press {
            action.op = .click
            expected.op = expected.op == .press ? .click : expected.op
        }
        if mode == "D2-roundtrip" { action = try Action.parse(action.json) }
        if i >= 50,
            (try? gate.offer(Action(.press, s.elements.max { $0.center.x < $1.center.x }!.id), s, old)) != nil
        {
            return ("stale", ms)
        }
        if action.op == .ask { return (expected == action ? "clarified" : "overAsk", ms) }
        let t = try gate.offer(action, s, gate.epoch)
        var fresh = s
        if fixtures[i].gold.op == "cancel" {
            fresh.window += 1
            if (try? gate.claim(t, fresh, confirmed: true, at: 0.35)) != nil { return ("stale", ms) }
            return ("blockedChange", ms)
        }
        try gate.claim(t, fresh, confirmed: true, at: 0.35)
        gate.sent()
        gate.finish(action.op, verified: action == expected)
        return (action == expected ? "correct" : "wrong", ms)
    } catch {
        return ((error as? URLError)?.code == .timedOut ? "timeout" : "invalid", (now() - start) * 1000)
    }
}
let provider = Provider(rawValue: option("provider", "ollama")) ?? .ollama
let config = Config(provider, option("model", "qwen3.5:0.8b"), port: Int(option("port", "")))
switch command {
case "probe":
    for c in [
        Config(.tensorfold, "bench"), Config(.tensorfold, "SenseNova-Loop-9B"), config,
        Config(.llama, "local"), Config(.mlx, "local"),
    ] {
        let e = Engine(c)
        do {
            guard try await e.installed() else {
                print(c.provider, c.model, "blocked: model missing")
                continue
            }
            let scene = Scene(0, seed: seed)
            for short in [false, true] {
                let t = now()
                do {
                    let a = try await e.decide(scene.goal, scene.snapshot, short: short, timeout: 30)
                    print(c.model, short ? "enum" : "json", a == gold(0, scene.snapshot), (now() - t) * 1000)
                } catch { print("failed", error) }
            }
            let task = Task { try await e.decide(scene.goal, scene.snapshot) }
            task.cancel()
            print("client cancel", (try? await task.value) == nil, "server unknown")
        } catch { print(c.provider, c.model, "blocked", error.localizedDescription) }
    }
    print(
        "EXL3 Metal unknown. Qwen4 Sushi 16 GiB preflight:",
        ProcessInfo.processInfo.physicalMemory >= 16 * 1024 * 1024 * 1024)
case "replay", "compare":
    var modes = ["D0"]
    switch matrix {
    case "inference": modes = ["D0", "D2-roundtrip", "D1", "D2"]
    case "frames":
        FrameExperiment.run()
        exit(0)
    case "vision":
        try await Visual.run(
            config, rounds: Int(option("rounds", "1")) ?? 1, withModel: args.contains("--image"))
        exit(0)
    case "actions": modes = ["X0", "X1", "X2"]
    case "speech":
        modes = ["S0"]
        print("S1–S4 require audio lab")
    case "perception":
        modes = ["P0"]
        print("P1–P8 require macOS lab")
    case "core": break
    default: exit(2)
    }
    var rows = [Row]()
    let url = directory.appendingPathComponent(run + ".jsonl")
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    if args.contains("--only") {
        modes = modes.filter { $0 == option("only", "") }
        guard !modes.isEmpty else { exit(2) }
    }
    for mode in modes {
        let engine = ["D1", "D2"].contains(mode) ? Engine(config) : nil
        if let engine {
            guard (try? await engine.installed()) == true else {
                print(mode, "blocked")
                continue
            }
            for _ in 0..<3 { _ = await exercise(0, mode, engine) }
        }
        var rng = RandomSeed(seed)
        for round in 0..<max(1, Int(option("rounds", "1")) ?? 1) {
            for i in (0..<60).shuffled(using: &rng) {
                let (result, ms) = await exercise(i, mode, engine)
                let row = Row(
                    run: run, seed: seed,
                    mode: matrix + "-" + mode + (engine == nil ? "" : "-" + config.model), round: round,
                    index: i, result: result, ms: ms, order: rows.count)
                rows.append(row)
                try handle.write(contentsOf: JSONEncoder().encode(row) + Data([10]))
            }
        }
        summary(rows.filter { $0.mode.contains("-" + mode) })
    }
    try handle.close()
case "report":
    for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    where file.pathExtension == "jsonl" {
        print(file.lastPathComponent)
        summary(
            try Data(contentsOf: file).split(separator: 10).compactMap {
                try? JSONDecoder().decode(Row.self, from: $0)
            })
    }
default: exit(2)
}
