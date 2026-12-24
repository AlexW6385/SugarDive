import Foundation

/// Arithmetic is done here and not by the model, which only writes down what is to be calculated.
enum Sum {
    /// 算一下35除以35 is written down as 35/35. Nil unless the phrase is nothing but a sum.
    static func said(_ phrase: String) -> String? {
        var k = key(phrase)
        for w in ["^(请|帮我|给我)*(再)?(算算|算一算|算一下|计算一下|计算|算)?", "(等于)?(是)?(多少|几)?$"] {
            k = k.replacingOccurrences(of: w, with: "", options: .regularExpression)
        }
        k = Transcript.digits(k)
        for (w, sign) in [
            ("除以", "/"), ("乘以", "*"), ("加上", "+"), ("减去", "-"), ("乘", "*"), ("加", "+"), ("减", "-"),
        ] {
            k = k.replacingOccurrences(of: w, with: sign)
        }
        guard k.contains(where: "+-*/×÷".contains), k.first?.isNumber == true else { return nil }
        return of(k).map(\.text)
    }
    static func of(_ text: String) -> (text: String, value: String)? {
        var t = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        for (a, b) in [("×", "*"), ("÷", "/"), ("x", "*"), ("−", "-"), ("=", ""), (" ", ""), (",", "")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        let chars = Array(t)
        guard (1...80).contains(chars.count), chars.contains(where: \.isNumber) else { return nil }
        var i = 0
        func take(_ c: Character) -> Bool {
            guard i < chars.count, chars[i] == c else { return false }
            i += 1
            return true
        }
        func atom() -> Decimal? {
            if take("-") { return atom().map { -$0 } }
            if take("(") {
                let v = sum()
                return take(")") ? v : nil
            }
            var digits = ""
            while i < chars.count, chars[i].isASCII, chars[i].isNumber || chars[i] == "." {
                digits.append(chars[i])
                i += 1
            }
            guard var v = Decimal(string: digits, locale: Locale(identifier: "en_US")) else { return nil }
            if take("%") { v /= 100 }
            return v
        }
        func product() -> Decimal? {
            guard var v = atom() else { return nil }
            while true {
                if take("*") {
                    guard let w = atom() else { return nil }
                    v *= w
                } else if take("/") {
                    guard let w = atom(), w != 0 else { return nil }
                    v /= w
                } else {
                    return v
                }
            }
        }
        func sum() -> Decimal? {
            guard var v = product() else { return nil }
            while true {
                if take("+") {
                    guard let w = product() else { return nil }
                    v += w
                } else if take("-") {
                    guard let w = product() else { return nil }
                    v -= w
                } else {
                    return v
                }
            }
        }
        guard var v = sum(), i == chars.count else { return nil }
        var out = Decimal()
        NSDecimalRound(&out, &v, 8, .plain)
        return (t, "\(out)")
    }
}
