import Foundation

/// Finds what was probably said when a transcript makes no sense. Speech recognition that gets the words
/// wrong is usually still close in sound, and only so many phrases make sense on a given screen.
struct Ear {
    struct Match {
        let phrase: String
        /// Share of the syllables that differ, similar ones counted in part.
        let distance: Double
        /// The name sounds exactly right and the words before it nearly so.
        let sure: Bool
    }
    private struct Part {
        let text: String, sounds: [Int]
    }
    private var syllables = [String](), numbers = [String: Int]()
    private var openers = [Part](), pointers = [Part](), launchers = [Part](), whole = [Part]()
    private var names = [Part](), menus = [Part](), apps = [Part]()

    /// `names` are in the window, where a position can come before them. `short` are answers that make sense
    /// right now, such as 左边的 or 确定.
    init(names: [String], menus: [String], apps: [String], short: [String]) {
        let plain = Words.openers.filter { !Words.launchers.contains($0) }
        openers = plain.map { part($0) }
        // 点左边的 and 点第二个 are said in one breath, so both together are one beginning.
        pointers = plain.flatMap { o in Words.pointers.map { part(o + $0) } }
        launchers = (Words.launchers + ["打开", "关闭", "关掉"]).map { part($0) }
        whole = (Ear.commands + short).map { part($0) }
        self.names = names.map { part($0) }
        self.menus = menus.map { part($0) }
        self.apps = apps.map { part($0) }
    }
    private static let commands =
        Words.whole + Command.named.keys.filter { $0.count > 1 && $0.allSatisfy(\.han) }
    private mutating func part(_ text: String) -> Part {
        Part(
            text: text,
            sounds: Sound.of(text).map { s in
                if let n = numbers[s] { return n }
                numbers[s] = syllables.count
                syllables.append(s)
                return syllables.count - 1
            })
    }

    /// The phrase with its first word replaced by one that begins requests and sounds nearly the same.
    /// 点 is short and unstressed, and the recognizer often returns 脸, 连 or 天 for it.
    static func openings(_ phrase: String) -> [String] {
        let k = key(phrase)
        return Words.openers.compactMap { o in
            let first = String(k.prefix(o.count))
            guard k.count > o.count, first != o, first.allSatisfy(\.han),
                Sound.distance(o, first) <= (o.count == 1 ? 0.25 : 0.5)
            else { return nil }
            return o + k.dropFirst(o.count)
        }
    }
    /// How far a phrase may be off and still be worth a question. At this distance 25 of 44 badly
    /// misheard commands are found, and 2 of 101 everyday sentences are taken for one.
    static let near = 0.27

    func closest(_ versions: [String]) -> Match? {
        versions.compactMap(closest).min { $0.distance < $1.distance }
    }
    private func closest(_ version: String) -> Match? {
        let heard = Sound.of(key(version))
        let n = heard.count
        guard (2...16).contains(n) else { return nil }
        let apart = syllables.map { s in heard.map { Sound.apart(s, $0) } }
        var best: (cost: Double, share: Double, phrase: String, sure: Bool)?
        func offer(_ cost: Double, _ length: Int, _ phrase: @autoclosure () -> String, _ sure: Bool) {
            let share = cost / Double(max(n, length))
            if share < best?.share ?? .infinity { best = (cost, share, phrase(), sure) }
        }
        for w in whole {
            var cost: Double = edits(w.sounds.count, n) { apart[w.sounds[$0]][$1] }
            // A soft first syllable gets lost between the mouth and the microphone: 回去 was 切回去.
            if w.sounds.count == n + 1, n > 1,
                zip(w.sounds.dropFirst(), 0...).allSatisfy({ apart[$0][$1] == 0 })
            {
                cost = 0.5
            }
            offer(cost, w.sounds.count, w.text, cost == 0 || (cost < 0.35 && w.sounds.count > 3))
        }
        // The best beginning for every place where the name could start.
        func beginnings(_ list: [Part]) -> [(cost: Double, part: Part)] {
            var out = [(cost: Double, part: Part)](repeating: (.infinity, list[0]), count: n + 1)
            for p in list {
                let row: [Double] = edits(p.sounds.count, n) { apart[p.sounds[$0]][$1] }
                for (j, cost) in row.enumerated() where cost < out[j].cost { out[j] = (cost, p) }
            }
            return out
        }
        let plain = beginnings(openers)
        let placed = beginnings(pointers)
        // 切换到所有 was an app, never the button 搜索.
        let launch = beginnings(launchers)
        // What is on screen is few and in sight. A menu item or an app has to sound more like itself, which a
        // long and well heard beginning such as 切换到 would hide.
        for (list, starts, limit) in [
            (names, [plain, placed], 1), (menus, [plain], 0.4), (apps, [launch], 0.4),
        ] {
            for name in list {
                let m = name.sounds.count
                // From the end, so that the row holds every part of the phrase the name could fill.
                let row: [Double] = edits(m, n) { apart[name.sounds[m - 1 - $0]][n - 1 - $1] }
                for start in starts {
                    for (j, begin) in start.enumerated() where j > 0 && j < n {
                        let rest = row[n - j]
                        guard rest <= limit * Double(m) else { continue }
                        offer(
                            begin.cost + rest, begin.part.sounds.count + m, begin.part.text + name.text,
                            rest == 0 && begin.cost < 0.35)
                    }
                }
            }
        }
        return best.map { Match(phrase: $0.phrase, distance: $0.share, sure: $0.sure) }
    }
}
