import Core
import Foundation

/// Expected movement expressed in the AX control's own units.
enum Position {
    case target(Double, tolerance: Double)
    case move(from: Double, direction: Int)

    func accepts(_ reading: Double) -> Bool {
        guard reading.isFinite else { return false }
        switch self {
        case .target(let target, let tolerance): return abs(reading - target) <= tolerance
        case .move(let from, let direction): return (reading - from) * Double(direction) > 0
        }
    }

    static func slider(_ text: String, min low: Double, max high: Double) -> Position? {
        let length = high - low
        guard low.isFinite, high.isFinite, length.isFinite, length > 0,
            let share = Chord.share(text, of: length), (0...1).contains(share)
        else { return nil }
        return .target(low + share * length, tolerance: length * 0.02)
    }

    /// AX scroll bars are normalized. The document extent is optional and often missing on the web.
    static func scroll(_ s: Scroll, times: Int, from start: Double, viewport: Double, document: Double?)
        -> Position?
    {
        guard (0...1).contains(start), viewport > 0 else { return nil }
        let sign = s.y != 0 ? s.y : s.x
        guard sign == 1 || sign == -1 else { return nil }
        let end = sign > 0 ? 1.0 : 0.0
        if s.percent == 0 || start == end { return .target(end, tolerance: 0.001) }
        guard let document, document.isFinite, document > viewport else {
            return .move(from: start, direction: sign)
        }
        let delta = viewport / (document - viewport) * Double(s.percent) / 100 * Double(times)
        let goal = min(1, max(0, start + delta * Double(sign)))
        return .target(goal, tolerance: min(0.01, abs(goal - start) / 2))
    }
}
