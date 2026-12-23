import Foundation

public enum Phase: String, Sendable { case idle, planning, preview, executing, verifying, asking }

public struct Ticket: Sendable {
    public let epoch: Int, snapshot: Snapshot, plan: Plan, nonce: UUID
}

/// Lets one offered plan through, once. Every new request, correction or stop raises the epoch, which
/// voids all earlier tickets. Never suspend between claim and dispatch.
public struct Gate: Sendable {
    public private(set) var epoch = 0, phase: Phase = .idle
    private var nonce: UUID?
    public init() {}
    public mutating func revoke(_ phase: Phase = .idle) {
        epoch += 1
        nonce = nil
        self.phase = phase
    }
    public mutating func offer(_ plan: Plan, _ s: Snapshot, _ expected: Int) throws -> Ticket {
        guard epoch == expected, phase == .planning, nonce == nil else { throw Problem.stale }
        try plan.check()
        let n = UUID()
        nonce = n
        phase = .preview
        return Ticket(epoch: epoch, snapshot: s, plan: plan, nonce: n)
    }
    /// `fresh` is the plan as the screen shows it at this moment.
    public mutating func claim(_ t: Ticket, _ fresh: Plan, allowed: Bool, at: Double = now()) throws {
        guard phase == .preview, nonce == t.nonce, t.epoch == epoch, fresh == t.plan, allowed,
            at - t.snapshot.time <= 20, at >= t.snapshot.time
        else { throw Problem.stale }
        try fresh.check()
        nonce = nil
        phase = .executing
    }
    public mutating func sent() { phase = .verifying }
}

/// The same epoch, readable from the thread that posts events, so a stop reaches a drag halfway.
public final class Interlock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    public init() {}
    public func update(_ epoch: Int) { lock.withLock { current = epoch } }
    public func check(_ epoch: Int) throws {
        try lock.withLock { guard current == epoch else { throw Problem.stale } }
    }
}

public enum Trajectory {
    /// Calls `release` exactly once after the first `post`, however the drag ends.
    public static func drag(
        from: CGPoint, to: CGPoint, check: () throws -> Void, post: (CGPoint, Bool) -> Void,
        release: (CGPoint) -> Void
    ) throws {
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

/// Vision reports boxes with a bottom left origin, relative to the image.
public func visionRect(_ r: CGRect, in b: CGRect) -> CGRect {
    CGRect(
        x: b.minX + r.minX * b.width, y: b.minY + (1 - r.maxY) * b.height, width: r.width * b.width,
        height: r.height * b.height)
}
