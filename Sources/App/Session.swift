import AVFoundation
import AppKit
import Audio
import Core
import Inference
import Mac
import Speech
import SwiftUI

@MainActor final class Session: ObservableObject {
    @Published var text = ""
    @Published var message = "先试试「点右边的收藏」"
    @Published var phase = "体验模式"
    @Published var demo = true
    @Published var settings = false
    @Published var preview: Ticket?
    @Published var choices = [Element]()
    // The action behind each number, so choosing keeps the verb the user asked for.
    var picks = [Action]()
    @Published var listening = false
    @Published var auto = false
    @Published var multi = false
    @Published var mode = "P0"
    @Published var model = false
    @Published var modelName = "qwen3.5:0.8b"
    @Published var provider = Provider.ollama
    @Published var port = "11439"
    @Published var method = "X2"
    @Published var hold = false
    @Published var notify = true
    var pressed = false, ending = false, began = now()
    @Published var offline = false
    @Published var vad = true
    @Published var wake = false
    var awake = false
    var sequenceWindow: Snapshot?
    @Published var speech = "final"
    @Published var pause = 600
    var gate = Gate(), job: Task<Void, Never>?, delay: Task<Void, Never>?, client: Engine?
    let desktop = Desktop(), mic = Microphone(), pixels = Pixels(), interlock = Interlock()
    var overlay = [NSPanel](), context: Snapshot?, previousGoal = "", lastPartial = "",
        remaining = [String](), depth = 0
    var wasTrusted = false, wasVisible = false, voiceFinal = "", pendingVoice = false
    var monitorAvailable = false
    var visual: Bool { ["P2", "P3", "P4", "P7"].contains(mode) }
    func clearOverlay() {
        for panel in overlay { panel.orderOut(nil) }
        overlay = []
    }
    func invalidate(_ state: Phase) {
        gate.revoke(state)
        interlock.update(gate.epoch)
        job?.cancel()
        delay?.cancel()
        client?.cancel()
        client = nil
        clearOverlay()
        preview = nil
        choices = []
        picks = []
        context = nil
    }
    func stop(_ note: String = "已停止 · 已发出的操作可能生效") {
        invalidate(.paused)
        mic.stop()
        listening = false
        text = ""
        phase = "已暂停"
        message = note
        remaining = []
        previousGoal = ""
        sequenceWindow = nil
        lastPartial = ""
        voiceFinal = ""
        pendingVoice = false
        ending = false
        pressed = false
        Task {
            await desktop.clear()
            await pixels.stop()
        }
    }
    func check(_ epoch: Int) throws {
        guard epoch == gate.epoch, !Task.isCancelled else { throw Problem.stale }
    }
    func draw(_ items: [Element], numbered: Bool) {
        clearOverlay()
        guard !demo else { return }
        for (i, e) in items.enumerated() {
            var r = e.rect
            r.origin.y = CGDisplayBounds(CGMainDisplayID()).height - r.maxY
            let panel = NSPanel(
                contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.contentView = NSHostingView(
                rootView: RoundedRectangle(cornerRadius: 5).stroke(Color.teal, lineWidth: 5).background(
                    Color.teal.opacity(0.14)
                ).overlay(alignment: .topLeading) {
                    if numbered {
                        Text("\(i+1)").bold().foregroundStyle(.white).padding(3).background(Color.indigo)
                    }
                })
            panel.orderFrontRegardless()
            overlay.append(panel)
        }
    }
    func holdDown() {
        guard !pressed else { return }
        if !listening { toggleVoice() }
        pressed = true
        awake = true
    }
    func holdUp() {
        guard pressed else { return }
        pressed = false
        ending = true
        mic.endPhrase()
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self.ending && !self.pressed { stop("未收到完整语音") }
        }
    }
    func toggleVoice() {
        if listening {
            stop()
            return
        }
        stop("")
        listening = true
        phase = "在听"
        message = "说「停止」结束，敏感操作请手动完成。"
        awake = !wake
        if wake { phase = "等待「小糖」" }
        mic.offline = offline
        mic.vad = vad
        mic.pause = pause
        mic.emit = { [weak self] event in self?.voice(event) }
        mic.labels = []
        Task {
            // Knowing the visible labels first makes them easier to recognize.
            if !demo, AXIsProcessTrusted(), let s = try? await desktop.observe(cached: true) {
                hint(s)
            }
            if listening && !mic.active { mic.start() }
        }
    }
    func hint(_ s: Snapshot) {
        mic.labels = Array(Set(s.elements.map(\.label).filter { (2...20).contains($0.count) }).sorted().prefix(60))
    }
    func voice(_ event: VoiceEvent) {
        switch event {
        case .failure: stop("设备端中文识别不可用，请检查语言包和权限，或打字。")
        case .onset:
            guard awake else { return }
            if gate.phase == .executing || gate.phase == .verifying { pendingVoice = true }
            if gate.phase != .clarifying {
                invalidate(.listening)
                remaining = []
            }
            delay?.cancel()
            phase = "在听"
        case .partial(let raw), .final(let raw):
            let q = Spoken.normalize(raw)
            if q == "停" || ["停止", "算了", "取消", "停下"].contains(where: q.contains) {
                stop()
                return
            }
            if !awake {
                guard q.contains("小糖") else { return }
                if case .final = event {
                    awake = true
                    phase = "在听"
                    message = "已唤醒，请说指令"
                }
                return
            }
            text = q
            delay?.cancel()
            if case .final = event {
                if hold {
                    mic.stop()
                    listening = false
                    ending = false
                    pressed = false
                }
                lastPartial = ""
                if pendingVoice {
                    pendingVoice = false
                    stop("上一步可能已生效，请核对后重新指示")
                    return
                }
                if q == voiceFinal {
                    voiceFinal = ""
                    return
                }
                submit(q)
                return
            }
            if preview != nil || gate.phase == .planning { invalidate(.listening) }
            if speech != "final", !demo, context == nil, AXIsProcessTrusted(), lastPartial.isEmpty {
                Task { _ = try? await desktop.observe(cached: true) }
            }
            let stable = lastPartial == q
            lastPartial = q
            delay = Task {
                try? await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000)
                guard !Task.isCancelled, self.listening, !["改成", "不要", "等下"].contains(where: q.hasSuffix)
                else { return }
                if self.speech == "stable", stable, ["下翻半页", "上翻半页"].contains(q), !self.pendingVoice {
                    self.voiceFinal = q
                    self.submit(q)
                }
                if !self.hold { self.mic.endPhrase() }
            }
        }
    }
    func editing(_ new: String) {
        if preview != nil || [.planning, .executing, .verifying].contains(gate.phase) {
            invalidate(.listening)
            remaining = []
            phase = "已取消上个计划"
            message = "请提交新指令"
        }
        text = new
    }
    func submit(_ input: String) {
        var q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["停止", "停", "取消", "算了"].contains(q) {
            stop()
            return
        }
        if !q.hasPrefix("输入"), ["不要", "等下", "别动"].contains(where: q.contains) {
            stop()
            return
        }
        if let s = context, !choices.isEmpty {
            let n =
                Int(q)
                ?? ["第一个", "第二个", "第三个", "第四个", "第五个", "第六个", "第七个", "第八个", "第九个"].firstIndex(of: q).map {
                    $0 + 1
                }
            if let n, choices.indices.contains(n - 1) {
                choose(n - 1, s)
                return
            }
        }
        guard !q.isEmpty, q.hasPrefix("输入") || !["不要", "等下", "改成"].contains(where: q.hasSuffix) else {
            message = "请补充完整指令"
            return
        }
        if !q.hasPrefix("输入") {
            for correction in ["不左边", "不右边", "不对左边", "不对右边"] where q.contains(correction) {
                q = q.replacingOccurrences(of: correction, with: "不，" + String(correction.suffix(2)))
            }
        }
        if !q.hasPrefix("输入") && (q.contains("不对") || q.contains("改成")) {
            q = q.replacingOccurrences(of: "不对，", with: "不，").replacingOccurrences(of: "改成", with: "不，")
        }
        if !q.hasPrefix("输入"), let part = q.components(separatedBy: "不，").last, q.contains("不，") {
            let base = q.components(separatedBy: "不，")[0]
            if !base.isEmpty { previousGoal = base }
            q = part
        }
        if ["左边的", "左边", "换左边那个", "右边的", "右边", "换右边那个"].contains(q), !previousGoal.isEmpty {
            q = previousGoal.replacingOccurrences(
                of: q.contains("左") ? "右" : "左", with: q.contains("左") ? "左" : "右")
        }
        let parts = multi && !q.hasPrefix("输入") ? q.components(separatedBy: "然后") : [q]
        guard parts.count <= 6 else {
            stop("一次最多六步")
            return
        }
        sequenceWindow = nil
        remaining = Array(parts.dropFirst())
        start(parts[0])
    }
    func start(_ q: String) {
        invalidate(.planning)
        began = now()
        previousGoal = q
        text = ""
        phase = "正在定位"
        message = q
        let epoch = gate.epoch
        job = Task {
            do {
                try check(epoch)
                if q.hasPrefix("等待") {
                    let raw = String(q.dropFirst(2))
                    let seconds = raw.hasSuffix("秒") && !raw.hasSuffix("毫秒")
                    let value =
                        Double(
                            raw.replacingOccurrences(of: "毫秒", with: "").replacingOccurrences(
                                of: "秒", with: "")) ?? 0
                    let duration = value * (seconds ? 1000 : 1)
                    guard (50...2000).contains(duration) else {
                        stop("等待范围为 50 到 2000 毫秒")
                        return
                    }
                    try await Task.sleep(nanoseconds: UInt64(duration) * 1_000_000)
                    try check(epoch)
                }
                var s: Snapshot
                if demo {
                    s = Scene(10, seed: 42).snapshot
                    s.time = now()
                } else {
                    guard AXIsProcessTrusted() else {
                        stop("请在设置中授权辅助功能，或切换到体验模式")
                        return
                    }
                    wasTrusted = true
                    s = try await desktop.observe(cached: mode != "P0")
                    try check(epoch)
                    if s.partial {
                        s = try await desktop.observe(limit: 900)
                    }
                }
                try check(epoch)
                if listening && !demo { hint(s) }
                if let original = sequenceWindow, !original.same(s) {
                    stop("多步操作已遇到新窗口，请重新指示")
                    return
                }
                if !remaining.isEmpty && sequenceWindow == nil { sequenceWindow = s }
                if q.hasPrefix("等待") || q == "重新观察" {
                    if remaining.isEmpty { clarify(s) } else { start(remaining.removeFirst()) }
                    return
                }
                if !demo, q.contains("拖"), !q.hasPrefix("输入") {
                    s = try await desktop.dropTargets(s)
                    try check(epoch)
                }
                var found = Local.resolve(q, s)
                if !demo, visual, mode != "P7" || (found.action.op == .ask && found.options.isEmpty),
                    CGPreflightScreenCaptureAccess()
                {
                    wasVisible = true
                    guard await desktop.allowPixels(s) else { throw Problem.denied }
                    try check(epoch)
                    let items = try await pixels.read(s, mode: mode == "P7" ? "P4" : mode)
                    try check(epoch)
                    let current = try await desktop.observe(limit: 900, onlyPID: s.pid)
                    try check(epoch)
                    guard current.same(s), await desktop.allowPixels(current) else { throw Problem.stale }
                    s = try await desktop.bind(current, items)
                    found = Local.resolve(q, s)
                }
                var a = found.action
                try check(epoch)
                if mode == "P8" || q == "网格" {
                    try await grid(s, s.bounds, 0, epoch)
                    return
                }
                // Equal candidates are the user's choice, not the model's.
                if model && !demo && a.op == .ask && found.options.isEmpty && !q.hasPrefix("输入") {
                    guard let number = Int(port) else { throw Problem.invalid }
                    let engine = Engine(Config(provider, modelName, port: number))
                    client = engine
                    do {
                        guard try await engine.installed() else { throw Problem.unavailable }
                        let test = Scene(0, seed: 42)
                        guard
                            try await engine.decide(test.goal, test.snapshot)
                                == Local.decide(test.goal, test.snapshot)
                        else { throw Problem.invalid }
                        try check(epoch)
                        a = try await engine.decide(q, s)
                    } catch {
                        try check(epoch)
                        message = "模型不可用，请手动选择"
                    }
                }
                try check(epoch)
                if a.op == .ask || a.target == nil {
                    clarify(s, found.options)
                    return
                }
                try offer(a, s, epoch)
            } catch { if epoch == gate.epoch { stop("无法安全定位，请检查窗口、授权和目标") } }
        }
    }
    func clarify(_ s: Snapshot, _ options: [Action] = []) {
        gate.revoke(.clarifying)
        interlock.update(gate.epoch)
        context = s
        phase = "请选择编号"
        let fallback = s.elements.filter {
            $0.enabled && ($0.verbs.contains(.press) || $0.verbs.contains(.click))
        }.map { Action($0.verbs.contains(.press) ? .press : .click, $0.id) }
        picks = Array((options.isEmpty ? fallback : options).prefix(18))
        choices = picks.compactMap { s.get($0.target) }
        if choices.isEmpty { message = "没有可用目标，试试输入「网格」" } else { draw(choices, numbered: true) }
    }
    func grid(_ s: Snapshot, _ area: CGRect, _ level: Int, _ epoch: Int) async throws {
        var cells = [Element]()
        let width = area.width / 3
        let height = area.height / 3
        for i in 0..<9 {
            let pos = CGRect(
                x: area.minX + CGFloat(i % 3) * width, y: area.minY + CGFloat(i / 3) * height, width: width,
                height: height)
            cells.append(Element(2000 + level * 9 + i, "grid", "区域 \(i+1)", pos, [.click]))
        }
        let bound = demo ? s : try await desktop.bind(s, cells)
        try check(epoch)
        depth = level
        clarify(bound)
        message = level < 2 ? "选择区域继续放大 · \(level+1)/3" : "选择落点后预览"
    }
    func choose(_ index: Int, _ s: Snapshot) {
        guard choices.indices.contains(index), context?.id == s.id else { return }
        let item = choices[index]
        let pick = picks[index]
        invalidate(.planning)
        let epoch = gate.epoch
        job = Task {
            do {
                try check(epoch)
                if item.role == "grid" && depth < 2 {
                    try await grid(s, item.rect, depth + 1, epoch)
                } else {
                    try offer(pick, s, epoch)
                }
            } catch { if gate.epoch == epoch { stop("目标已失效") } }
        }
    }
    func offer(_ action: Action, _ s: Snapshot, _ epoch: Int) throws {
        var a = action
        if method == "X1" && a.op == .press { a.op = .click }
        if method == "X0" && [.click, .rightClick, .doubleClick].contains(a.op) { throw Problem.denied }
        let t = try gate.offer(a, s, epoch)
        preview = t
        phase = "等待确认"
        message = demo ? "体验模式 · 不会操作桌面" : "核对高亮和操作后再确认"
        draw([s.get(a.target), s.get(a.to)].compactMap { $0 }, numbered: false)
        if auto && !demo && !model && !s.partial && [.focus, .scroll, .move].contains(a.op)
            && monitorAvailable
        {
            confirm(t, manual: false)
        }
    }
    func confirm(_ t: Ticket, manual: Bool = true) {
        guard preview?.nonce == t.nonce else { return }
        preview = nil
        began = now()
        clearOverlay()
        phase = "正在复核"
        job = Task {
            do {
                if !demo, let target = t.snapshot.get(t.action.target), target.role == "OCR" {
                    guard CGPreflightScreenCaptureAccess() else { throw Problem.denied }
                    let fresh = try await pixels.read(t.snapshot, mode: "P2")
                    try check(t.epoch)
                    for id in [t.action.target, t.action.to].compactMap({ $0 }) {
                        guard let previous = t.snapshot.get(id),
                            fresh.contains(where: {
                                $0.label == previous.label && $0.rect.contains(previous.center)
                            })
                        else { throw Problem.stale }
                    }
                }
                let s = demo ? t.snapshot : try await desktop.review(t)
                try check(t.epoch)
                try gate.claim(t, s, confirmed: manual, auto: auto)
                phase = "正在执行"
                if !demo {
                    if [.typeText, .key, .hotkey].contains(t.action.op) { NSApp.keyWindow?.resignKey() }
                    try await desktop.execute(t, interlock)
                }
                try check(t.epoch)
                gate.sent()
                phase = "正在核验"
                if notify && !demo {
                    try await desktop.waitForChange(t.snapshot.version)
                } else {
                    try await Task.sleep(nanoseconds: 240_000_000)
                }
                try check(t.epoch)
                let ok = demo ? true : try await desktop.verify(t)
                try check(t.epoch)
                gate.finish(t.action.op, verified: ok)
                phase = ok ? "已核验" : "结果未知"
                if ok {
                    message = demo ? "模拟完成 · 可切换到前台窗口" : "已观察到目标变化"
                } else {
                    let responded = await desktop.responded(t)
                    try check(t.epoch)
                    message = responded ? "窗口有响应，但无法确认结果，请核对" : "没有观察到响应，请核对窗口，不会自动重试"
                    if !remaining.isEmpty { message += "。后续 \(remaining.count) 步未执行" }
                }
                if ok && !remaining.isEmpty {
                    start(remaining.removeFirst())
                } else {
                    remaining = []
                    sequenceWindow = nil
                    if !listening { await pixels.stop() }
                }
            } catch { if t.epoch == gate.epoch { stop("目标变化或操作未核验，已停止") } }
        }
    }
}
