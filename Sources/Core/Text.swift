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
    /// What the recognizer writes, the way people write it: CLICK SUGAR DIVE becomes click SugarDive when there is
    /// something of that name.
    public static func tidy(_ raw: String, names: [String]) -> String {
        var words = raw.lowercased().split(separator: " ").map(String.init)
        // One piece can hold both scripts, as in 打开github.
        words = words.flatMap { w -> [String] in
            var out = [String]()
            var last: Bool?
            for c in w {
                if last == c.isASCII { out[out.count - 1].append(c) } else { out.append(String(c)) }
                last = c.isASCII
            }
            return out
        }
        for name in names.filter({ $0.count >= 3 && $0.allSatisfy(\.isASCII) && $0 != $0.lowercased() })
            .sorted(by: { $0.count > $1.count })
        {
            // It may be written in one piece or in several: GITHUB, but SUGAR DIVE.
            let whole = name.lowercased().filter { $0.isLetter || $0 == "'" }
            guard whole.count >= 3 else { continue }
            var i = 0
            while i < words.count {
                var n = 0, length = 0
                while i + n < words.count, length < whole.count {
                    length += words[i + n].count
                    n += 1
                }
                if length == whole.count, words[i..<i + n].joined() == whole { words.replaceSubrange(i..<i + n, with: [name]) }
                i += 1
            }
        }
        return words.reduce("") { a, b in
            guard let x = a.last, let y = b.first else { return a + b }
            return a + (x.isASCII && y.isASCII ? " " : "") + (b == "i" ? "I" : b)
        }
    }
    /// A name as the recognizer spells it: SugarDive is SUGAR DIVE and 播放 is 播 放. Other signs have no sound.
    static func spelled(_ name: String) -> String {
        var out = ""
        var last: Character = " "
        for c in name {
            if c.han {
                out += " \(c) "
            } else if c.isASCII, c.isLetter || c == "'" {
                out += (last.isLowercase && c.isUppercase ? " " : "") + c.uppercased()
            } else {
                out += " "
            }
            last = c
        }
        return out.split(separator: " ").joined(separator: " ")
    }
    /// Names of apps and controls that the recognizer should expect, those of apps also after the verb they come
    /// with. A few dozen help. Many more begin to be heard where nobody said them.
    public static func hints(_ names: [String], apps: [String]) -> String {
        var seen = Set<String>(), out = [String]()
        func add(_ name: String) {
            let s = spelled(name)
            guard (3...60).contains(s.count), out.count < 120, seen.insert(s).inserted else { return }
            out.append(s)
        }
        for app in apps.prefix(10) { for verb in ["", "打开", "切换到"] { add(verb + app) } }
        for name in names.filter({ $0.count <= 24 }) { add(name) }
        for app in apps.dropFirst(10).prefix(40) { add(app) }
        return out.joined(separator: "/")
    }
    /// 二十加三十 is 20加30. Only for sums, because 一下 and 三国 are no numbers.
    static func digits(_ text: String) -> String {
        var out = ""
        var rest = text[...]
        while let c = rest.first {
            if "一二两三四五六七八九十".contains(c), let (value, tail) = whole(rest) {
                out += String(value)
                rest = tail
            } else if c == "点", out.last?.isNumber == true, let d = rest.dropFirst().first, let (value, tail) = numeral(String(d)[...]), tail.isEmpty {
                out += "." + String(value)
                rest = rest.dropFirst(2)
            } else {
                out.append(c)
                rest = rest.dropFirst()
            }
        }
        return out
    }
    /// Up to 九千九百九十九万, which is more than anybody adds up aloud.
    private static func whole(_ text: Substring) -> (value: Int, rest: Substring)? {
        let units: [Character: Int] = ["一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, part = 0, digit = 0, last = 1
        var rest = text
        while let c = rest.first {
            if let n = units[c] {
                // 一二三 is spelled out and not a number of its own.
                guard digit == 0 else { break }
                digit = n
            } else if let size = ["十": 10, "百": 100, "千": 1000][c] {
                part += max(1, digit) * size
                (digit, last) = (0, size)
            } else if c == "万" {
                total += (part + digit) * 10_000
                (part, digit, last) = (0, 0, 10_000)
            } else if c == "零" {
                last = 1
            } else {
                break
            }
            rest = rest.dropFirst()
        }
        // 一百五 is 150.
        let value = total + part + (last >= 100 && digit > 0 ? digit * last / 10 : digit)
        return value > 0 ? (value, rest) : nil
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
