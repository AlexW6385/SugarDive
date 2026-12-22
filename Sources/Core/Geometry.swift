import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

public struct Mapping {
    public let source: CGRect, content: CGRect, turns: Int
    public init(source: CGRect, content: CGRect, turns: Int = 0) {
        self.source = source
        self.content = content
        self.turns = turns
    }
    public func quartz(_ point: CGPoint) throws -> CGPoint {
        guard !source.isEmpty, !content.isEmpty, content.contains(point), (0...3).contains(turns) else {
            throw Problem.invalid
        }
        var x = (point.x - content.minX) / content.width
        var y = (point.y - content.minY) / content.height
        for _ in 0..<turns { (x, y) = (y, 1 - x) }
        let result = CGPoint(x: source.minX + x * source.width, y: source.minY + y * source.height)
        guard source.contains(result) else { throw Problem.invalid }
        return result
    }
}
public struct Trajectory {
    public static func drag(
        from: CGPoint, to: CGPoint, check: () throws -> Void, post: (CGPoint, Bool) -> Void,
        release: (CGPoint) -> Void
    ) throws {
        guard hypot(from.x - to.x, from.y - to.y) <= 2000 else { throw Problem.denied }
        var point = from
        try check()
        post(point, true)
        defer { release(point) }
        for i in 1...24 {
            try check()
            let f = Double(i) / 24
            point = CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f)
            post(point, false)
        }
    }
}
