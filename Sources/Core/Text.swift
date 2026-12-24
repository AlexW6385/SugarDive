import Foundation

extension Character {
    var han: Bool { unicodeScalars.first.map { (0x3400...0x9FFF).contains($0.value) } ?? false }
    var word: Bool { isLetter || isNumber }
}

/// Text in a form that can be compared: lower case, half width, one space between Latin words and none
/// next to Chinese. Punctuation only separates.
public func key(_ text: String) -> String {
    let wide = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
    var out = [Character]()
    var gap = false
    for c in wide.lowercased() {
        if c.word {
            if gap, let last = out.last, !last.han, !c.han { out.append(" ") }
            out.append(c)
            gap = false
        } else if !["-", "\u{2011}", "\u{2010}", "'", "’", "\u{200E}", "\u{200B}"].contains(c) {
            gap = true
        }
    }
    if out.isEmpty {
        // A label made of symbols, such as + or =, still names something.
        return wide.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return String(out)
}

/// Mandarin syllables without tones, for comparing by sound. Speech recognition usually returns the
/// right sound, or nearly so, even when it writes the wrong characters.
public enum Sound {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var syllables = [Character: String]()
    private static let digits: [Character: String] = [
        "0": "ling", "1": "yi", "2": "er", "3": "san", "4": "si", "5": "wu", "6": "liu", "7": "qi", "8": "ba",
        "9": "jiu",
    ]
    private static func syllable(_ c: Character) -> String {
        lock.withLock {
            if let known = syllables[c] { return known }
            let s = String(c).applyingTransform(.mandarinToLatin, reverse: false) ?? String(c)
            var plain = s.applyingTransform(.stripDiacritics, reverse: false) ?? s
            // Written yan and wang, spoken ian and uang.
            for (spelled, said) in [("yi", "i"), ("yu", "u"), ("y", "i"), ("wu", "u"), ("w", "u")]
            where plain.hasPrefix(spelled) {
                plain = said + plain.dropFirst(spelled.count)
                break
            }
            syllables[c] = plain
            return plain
        }
    }
    /// One entry for each Chinese character or digit and one for each Latin word.
    public static func of(_ text: String) -> [String] {
        var out = [String]()
        var latin = ""
        func flush() {
            if !latin.isEmpty { out.append(latin) }
            latin = ""
        }
        for c in text {
            if c.han {
                flush()
                out.append(syllable(c))
            } else if let digit = digits[c] {
                flush()
                out.append(digit)
            } else if c == " " {
                flush()
            } else {
                latin.append(c)
            }
        }
        flush()
        return out
    }
    /// From 0 for the same syllable to 1 for nothing in common: the share of letters that differ.
    static func apart(_ a: String, _ b: String) -> Double {
        if a == b { return 0 }
        let x = Array(a.utf8)
        let y = Array(b.utf8)
        return edits(x.count, y.count) { x[$0] == y[$1] ? 0 : 1 } / Double(max(x.count, y.count, 1))
    }
    /// How many syllables differ, where similar ones count in part.
    public static func distance(_ a: String, _ b: String) -> Double {
        let x = of(a)
        let y = of(b)
        return edits(x.count, y.count) { apart(x[$0], y[$1]) }
    }
}

/// The cheapest way to turn one sequence into another. Adding or dropping an item costs 1.
func edits(_ n: Int, _ m: Int, _ swap: (Int, Int) -> Double) -> Double { edits(n, m, swap).last! }
/// The same for every beginning of the second sequence.
func edits(_ n: Int, _ m: Int, _ swap: (Int, Int) -> Double) -> [Double] {
    var row = (0...m).map(Double.init)
    for i in 0..<n {
        var corner = row[0]
        row[0] += 1
        for j in 0..<m {
            let up = row[j + 1]
            row[j + 1] = min(corner + swap(i, j), up + 1, row[j] + 1)
            corner = up
        }
    }
    return row
}

/// Length of the longest sequence of characters that both texts have in the same order.
func common(_ a: [Character], _ b: [Character]) -> Int {
    var row = [Int](repeating: 0, count: b.count + 1)
    for x in a {
        var corner = 0
        for (j, y) in b.enumerated() {
            let up = row[j + 1]
            row[j + 1] = x == y ? corner + 1 : max(up, row[j])
            corner = up
        }
    }
    return row[b.count]
}

/// Reads 3, 12, 三, 十二 or 二十一 at the start of the text.
func numeral(_ text: Substring) -> (value: Int, rest: Substring)? {
    let digits = text.prefix { $0.isASCII && $0.isNumber }
    if !digits.isEmpty { return Int(digits).map { ($0, text.dropFirst(digits.count)) } }
    let units: [Character: Int] = [
        "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]
    var rest = text
    var value = 0
    if let c = rest.first, let n = units[c] {
        value = n
        rest = rest.dropFirst()
    }
    if rest.first == "十" {
        rest = rest.dropFirst()
        value = max(1, value) * 10
        if let c = rest.first, let n = units[c] {
            value += n
            rest = rest.dropFirst()
        }
    }
    return value == 0 ? nil : (value, rest)
}

/// Other names for the same thing, taken from the translations that apps and the system ship with.
public struct Names: Sendable {
    /// From the front app itself and from macOS, in this order of trust.
    public var own: [String: [String]], shared: [String: [String]]
    public init(own: [String: [String]] = [:], shared: [String: [String]] = [:]) {
        self.own = own
        self.shared = shared
    }
    public func others(_ name: String) -> [String] {
        let k = key(name)
        return own[k] ?? shared[k] ?? []
    }
}

public enum Transcript {
    /// Joins the parts of a phrase, each with its versions, best first. The first result has the best of
    /// every part, the others differ from it in one part.
    public static func join(_ parts: [[String]]) -> [String] {
        func glue(_ list: [String]) -> String {
            list.reduce("") { a, b in
                guard let x = a.last, let y = b.first else { return a + b }
                return a + (x.isASCII && y.isASCII ? " " : "") + b
            }
        }
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty }) else { return [] }
        let best = parts.map { $0[0] }
        var out = [glue(best)]
        for (i, versions) in parts.enumerated() {
            for v in versions.dropFirst() {
                var other = best
                other[i] = v
                let t = glue(other)
                if !out.contains(t) { out.append(t) }
            }
        }
        return out
    }
    /// The final versions of a part, and the last guess made while it was spoken. That is sometimes right where
    /// the final ones are not, as with 切换到Chrome and 切换到所有. A guess that is only a beginning says nothing.
    public static func final(_ versions: [String], after guess: String?) -> [String] {
        guard let best = versions.first, let guess, !guess.isEmpty, !versions.contains(guess),
            !best.hasPrefix(guess), !Reader.bare(guess), Sound.of(guess).count + 2 >= Sound.of(best).count
        else { return versions }
        return versions + [guess]
    }
    /// What the recognizer should expect: the words of commands, the apps, those that run first, the names on
    /// screen and both together, since a name after its verb is heard better than either alone. After a pause in
    /// 打开 … Chrome only the name is missing. More than a hundred do not help.
    public static func expected(_ names: [String], apps: [String] = [], after phrase: String = "") -> [String]
    {
        func valid(_ name: String) -> Bool {
            (1...36).contains(name.count) && name.contains(where: \.isLetter)
                && name.rangeOfCharacter(from: .controlCharacters) == nil
        }
        let labels = names.filter(valid)
        let programs = apps.filter(valid)
        var all = [String](), seen = Set<String>()
        func add(_ value: String) {
            if all.count < 100, seen.insert(value.lowercased()).inserted { all.append(value) }
        }
        if Reader.bare(phrase) {
            for app in programs.prefix(60) { add(app) }
            for label in labels { add(label) }
            return all
        }
        // Keep some room for names that sort after a long list of ordinary labels.
        for word in Words.spoken { add(word) }
        for app in programs.prefix(10) { add("切换到" + app); add("打开" + app) }
        for label in labels.filter({ $0.contains { $0.isASCII && $0.isLetter } }).prefix(10) { add(label) }
        for app in programs.prefix(8) { add(app) }
        for name in labels { add("点" + name); add(name) }
        return all
    }

    /// Restore word boundaries only for known Latin app names after an explicit launch verb.
    /// An alternative never overwrites the original transcript or changes dictated content.
    public static func alternatives(_ versions: [String], apps: [String]) -> [String] {
        guard !versions.isEmpty else { return [] }
        var result = versions
        for phrase in versions.prefix(4) {
            guard let verb = ["打开", "启动", "切换到"].first(where: phrase.hasPrefix) else { continue }
            let name = phrase.dropFirst(verb.count).trimmingCharacters(in: .whitespaces)
            guard (3...48).contains(name.count),
                name.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == " ") }) else { continue }
            let joined = name.lowercased().filter { $0 != " " }
            guard joined.count >= 3 else { continue }
            var matches = Set(apps.filter { $0.lowercased().filter { $0 != " " } == joined })
            // A single missing internal letter in a spoken Latin name. Never rewrite free text.
            if matches.isEmpty, joined.count >= 4 {
                matches = Set(apps.filter { app in
                    let label = app.lowercased().filter { $0 != " " }
                    guard label.count == joined.count + 1, label.first == joined.first, label.last == joined.last,
                        label.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
                    var rest = joined[...]
                    for c in label where rest.first == c { rest = rest.dropFirst() }
                    return rest.isEmpty
                })
            }
            guard matches.count == 1, let app = matches.first, app.lowercased() != name.lowercased()
            else { continue }
            let candidate = verb + app
            if !result.contains(candidate) { result.append(candidate) }
        }
        return result
    }
}
