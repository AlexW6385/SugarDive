// Deterministic 60 s producer timeline. Never touches ScreenCaptureKit or a real display.
enum FrameExperiment {
    static func run() {
        print(
            "simulation only, ms; input fps, policy, complete, consumed, replaced, oldest dynamic input, max pending"
        )
        for fps in [5, 10, 15, 30] {
            for policy in ["command", "change", "1", "2", "5"] {
                var pending: Int?
                var busyUntil = 0
                var received = 0
                var used = 0
                var replaced = 0
                var age = 0
                var last = 0
                for ms in 0..<60000 {
                    let changed = ms == 0 || (ms >= 20000 && ms * fps / 1000 != (ms - 1) * fps / 1000)
                    if changed {
                        received += 1
                        last = ms
                    }
                    let tick = Int(policy).map { ms % (1000 / $0) == 0 } ?? false
                    if tick || (policy == "change" && changed) || (policy == "command" && ms % 7000 == 0) {
                        if pending != nil { replaced += 1 }
                        pending = last
                    }
                    if ms >= busyUntil, let sample = pending {
                        if ms >= 20000 { age = max(age, ms - sample) }
                        used += 1
                        busyUntil = ms + 500
                        pending = nil
                    }
                }
                print(fps, policy, received, used, replaced, age, 1)
            }
        }
    }
}
