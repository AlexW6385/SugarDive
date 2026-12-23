import AVFoundation
import AppKit
import ApplicationServices
import Audio
import Core
import Mac
import Speech

/// Checks on a real screen. They speak to the same flow as the person does and compare the result with what
/// the app itself reports.
@MainActor enum Check {
    static func status() {
        print(
            "accessibility=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess()) input=\(CGPreflightListenEventAccess()) microphone=\(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) speech=\(SFSpeechRecognizer.authorizationStatus() == .authorized) memoryMB=\(memory())"
        )
    }
    /// What Activity Monitor shows for this process.
    private static func memory() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return ok == KERN_SUCCESS ? Int(info.phys_footprint) / 1_048_576 : -1
    }
    static func run(_ suite: String, _ s: Session, _ argument: String) async {
        setvbuf(stdout, nil, _IONBF, 0)
        // Another one would hear the same words, and its panel lies in the same place.
        let me = NSRunningApplication.current
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: me.bundleIdentifier ?? "")
        where other != me { other.terminate() }
        let pulse = Pulse()
        await s.hands.prepare()
        var ok = true
        switch suite {
        case "permissions": status()
        case "request":
            _ = await Microphone.request()
            Permission.accessibility()
            _ = CGRequestListenEventAccess()
            _ = CGRequestScreenCaptureAccess()
            status()
        case "check": ok = await Trial(s).lab()
        case "check-requests": ok = await requests(s, argument)
        case "check-voice": ok = await Trial(s).voice(argument)
        case "check-listen": ok = await Trial(s).listen()
        case "check-tell": ok = await Trial(s).tell(argument)
        case "check-story": ok = await Trial(s).story(argument)
        default:
            print("unknown \(suite)")
            ok = false
        }
        let slow = pulse.moments.filter { $0.ms > 100 }.map { "\($0.ms) ms at \($0.at)" }
        print("the main thread was busy for \(pulse.longest) ms at most. \(slow.joined(separator: ", "))")
        print(ok ? "PASSED \(suite)" : "FAILED \(suite)")
        await s.hands.desktop.release()
        s.engine.stop()
        exit(ok ? 0 : 1)
    }
    static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }
}

/// Nothing can be clicked or heard while the main thread is busy, so every check watches that as well.
private final class Pulse: @unchecked Sendable {
    private let lock = NSLock(), begin = now()
    private var worst = 0, list = [(at: Int, ms: Int)]()
    var longest: Int { lock.withLock { worst } }
    var moments: [(at: Int, ms: Int)] { lock.withLock { list } }
    init() {
        Task.detached(priority: .high) { [weak self] in
            while let self {
                let start = now()
                await MainActor.run {}
                let ms = Int((now() - start) * 1000)
                self.lock.withLock {
                    self.worst = max(self.worst, ms)
                    if ms > 50 { self.list.append((Int((start - self.begin) * 1000), ms)) }
                }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }
    }
}

/// Says phrases to the flow and looks at what the app reports afterwards.
@MainActor private struct Trial {
    let s: Session
    init(_ s: Session) { self.s = s }
    private var flow: Flow { s.flow }

    /// Submits, agrees if asked, and returns once everything has settled. The times are from the words to the
    /// plan, and from the plan to the finished action.
    private func say(_ q: String) async -> (plan: Int, act: Int) {
        flow.submit(q)
        await rest()
        let plan = max(0, flow.planned - flow.received)
        if flow.phase == .preview {
            flow.confirm()
            await rest()
        }
        return (Int(plan * 1000), Int(max(0, flow.acted - flow.planned) * 1000))
    }
    private func rest() async {
        for _ in 0..<40 {
            let job = flow.job
            await job?.value
            try? await Task.sleep(nanoseconds: 1_000_000)
            // One step starts the next, so stop only when nothing new has begun.
            if flow.job == job, ![.planning, .executing, .verifying].contains(flow.phase) { return }
        }
    }
    private func open(_ url: URL, _ arguments: [String] = [], wait: Double = 0.8) async
        -> NSRunningApplication?
    {
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = arguments
        c.createsNewApplicationInstance = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else {
            return nil
        }
        for _ in 0..<150
        where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // The first start of an app can take a while to show its window.
        for _ in 0..<80 where wait > 0 {
            let e = AXUIElementCreateApplication(app.processIdentifier)
            if attribute(e, "AXFocusedWindow") != nil { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
        s.hands.only = app.processIdentifier
        return app
    }
    private func attribute(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    /// The status line that the lab and the test page write to.
    private func status(_ pid: pid_t) -> AXUIElement? {
        var queue = (attribute(AXUIElementCreateApplication(pid), "AXWindows") as? [AXUIElement]) ?? []
        var i = 0
        while i < queue.count, i < 900 {
            let e = queue[i]
            i += 1
            if line(e) != nil { return e }
            queue += attribute(e, "AXChildren") as? [AXUIElement] ?? []
        }
        return nil
    }
    private func line(_ e: AXUIElement) -> String? {
        for k in ["AXValue", "AXTitle", "AXDescription"] {
            if let t = attribute(e, k) as? String, t.hasPrefix("status: ") { return String(t.dropFirst(8)) }
        }
        return nil
    }
    private func median(_ list: [Int]) -> Int { list.isEmpty ? 0 : list.sorted()[list.count / 2] }

    /// Another app in front means that somebody is there.
    private func inFront(_ pid: pid_t) -> Bool {
        let front = NSWorkspace.shared.frontmostApplication
        return front == nil || front?.processIdentifier == pid
    }
    /// Runs the phrases and compares the status line of the target after each.
    private func table(
        _ name: String, _ pid: pid_t, _ rows: [(String, String)], while here: () -> Bool = { true }
    ) async -> Bool {
        let begin = now()
        var failed = 0
        var plans = [Int]()
        var runs = [Int]()
        var place: AXUIElement?
        for (q, want) in rows {
            guard inFront(pid), here() else {
                print("\(name) stopped, something else came to the front")
                return false
            }
            let t = await say(q)
            var got = ""
            // Pages and lists report a moment later.
            for _ in 0..<20 where !want.isEmpty {
                got = place.flatMap(line) ?? ""
                if got.isEmpty {
                    place = status(pid)
                    got = place.flatMap(line) ?? "nothing"
                }
                if got == want { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            let ok = want.isEmpty || got == want
            if !ok { failed += 1 }
            plans.append(t.plan)
            runs.append(t.act)
            print(
                "\(ok ? "ok  " : "FAIL") \(name) \(q) → \(want.isEmpty ? "" : got)\(ok ? "" : ", expected \(want)") planMS=\(t.plan) actMS=\(t.act) at=\(Int(now() - begin)) [\(flow.message)]\(ok ? "" : " trace: \(await s.hands.desktop.trace) text: \(TextReader.trace) \(s.hands.reading)")"
            )
        }
        print(
            "\(name) passed=\(rows.count - failed)/\(rows.count) planMS median=\(median(plans)) max=\(plans.max() ?? 0) actMS median=\(median(runs))"
        )
        return failed == 0
    }
    func lab() async -> Bool {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app")
        guard AXIsProcessTrusted(), let app = await open(url) else { return false }
        defer { app.terminate() }
        return await table(
            "lab", app.processIdentifier,
            [
                ("点分享", "pressed 分享 0"), ("点右边的收藏", "pressed 收藏 2"), ("点收藏", ""), ("左边的", "pressed 收藏 1"),
                ("点保存为模板", "pressed 保存为模板 0"), ("打开蓝牙", "蓝牙 on"), ("打开蓝牙", "蓝牙 on"), ("把蓝牙关掉", "蓝牙 off"),
                ("在备注里输入你好 World", "typed 备注: 你好 World"), ("全选", ""), ("输入abc，一二三", "typed 备注: abc，一二三"),
                ("搜索天气", "entered 搜索: 天气"), ("点文件3", "selected row 3"), ("双击文件5", "opened row 5"),
                ("右键文件2", ""), ("点复制路径", "menu 复制路径"),
                ("点颜色", ""), ("点绿色", "picked 绿色"), ("导出图片", "menu 导出图片"), ("保存", "menu 存储"),
                ("点文件菜单里的导出图片", "menu 导出图片"),
                ("把项目拖到目标文件夹", "dropped on 目标文件夹"), ("把项目拖到另一个窗口的文件夹", "dropped on 另一个窗口的文件夹"),
                ("点删除账户", ""),
                ("点分享然后点左边的收藏", "pressed 收藏 1"),
                ("滚到底部", ""), ("点文件200", "selected row 200"), ("回到顶部", ""), ("点文件1", "selected row 1"),
                ("往下翻半页", ""),
            ])
    }
    /// Recorded sentences, named 01 点分享.wav, spoken to the test window. Measures from the last sound to the
    /// highlighted plan and to the action.
    func voice(_ folder: String) async -> Bool {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app")
        guard
            let files = try? FileManager.default.contentsOfDirectory(atPath: folder).filter({
                $0.hasSuffix(".wav")
            }).sorted(), !files.isEmpty,
            AXIsProcessTrusted(), let app = await open(url)
        else { return false }
        defer { app.terminate() }
        var plans = [Int]()
        var acts = [Int]()
        for f in files {
            guard inFront(app.processIdentifier) else {
                print("voice stopped, another app came to the front")
                return false
            }
            let (planned, acted) = (flow.planned, flow.acted)
            guard
                let end = try? await s.rehearse(URL(fileURLWithPath: folder).appendingPathComponent(f))
            else { continue }
            await rest()
            let plan = flow.planned > planned ? Int((flow.planned - end) * 1000) : nil
            let act = flow.acted > acted ? Int((flow.acted - end) * 1000) : nil
            if let plan { plans.append(plan) }
            if let act { acts.append(act) }
            print(
                "voice \(f.dropLast(4)) → [\(flow.message)] planMS=\(plan.map(String.init) ?? "-") actMS=\(act.map(String.init) ?? "-") heard=\(s.last)"
            )
        }
        print(
            "voice files=\(files.count) planned=\(plans.count) planMS median=\(median(plans)) acted=\(acts.count) actMS median=\(median(acts))"
        )
        // One of them only asks which of two is meant.
        return acts.count >= files.count - 1
    }
    /// Speaks through the loudspeaker of this Mac into its microphone. Everything takes the way it takes for a
    /// person: the mouse on the button, the sound through the room, the words, the step and the action.
    func listen() async -> Bool {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app")
        guard let panel = NSApp.windows.first(where: { $0 is Panel }), AXIsProcessTrusted(),
            let app = await open(url)
        else { return false }
        defer { app.terminate() }
        panel.orderFrontRegardless()
        func button() async {
            let top = CGDisplayBounds(CGMainDisplayID()).height - panel.frame.maxY
            let p = CGPoint(x: panel.frame.minX + 27, y: top + 27)
            for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
                await Check.pause(0.05)
            }
            await Check.pause(0.4)
        }
        func speak(_ text: String) async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", "Tingting", text]
            await withCheckedContinuation { c in
                p.terminationHandler = { _ in c.resume() }
                do { try p.run() } catch { c.resume() }
            }
        }
        var failed = 0
        func expect(_ what: String, _ ok: Bool, _ more: String = "") {
            if !ok { failed += 1 }
            print("\(ok ? "ok  " : "FAIL") listen \(what) → [\(s.line)] \(more)")
        }
        await button()
        expect("on", s.listening)
        // The first time the Chinese language pack is downloaded, and the model takes a moment to start.
        for _ in 0..<240 where s.listening && (!s.mic.running || s.engine.state == .loading) {
            await Check.pause(0.5)
        }
        await Check.pause(2)
        var times = [Int]()
        for (text, want) in [
            ("往下滚", ""), ("回到顶部", ""), ("点分享", "pressed 分享 0"), ("点左边的收藏", "pressed 收藏 1"),
            ("打开蓝牙", "蓝牙 on"), ("搜索天气", "entered 搜索: 天气"), ("帮我把这个分享出去", "pressed 分享 0"),
            ("在备注里输入你好", "typed 备注: 你好"),
        ] {
            guard inFront(app.processIdentifier) else {
                print("listen stopped, another app came to the front")
                return false
            }
            let before = flow.acted
            await speak(text)
            func right() -> Bool {
                flow.acted > before && flow.heard.isEmpty
                    && (want.isEmpty || status(app.processIdentifier).flatMap(line) == want)
            }
            for _ in 0..<120 where !right() { await Check.pause(0.05) }
            if flow.acted > before { times.append(Int((flow.acted - s.lastVoice) * 1000)) }
            expect(
                text, right(), "heard=\(s.versions.prefix(2).joined(separator: "/")) ms=\(times.last ?? 0)")
        }
        await button()
        expect("off", !s.listening)
        let before = flow.acted
        await speak("往下滚")
        await Check.pause(1.5)
        expect("off means off", flow.acted == before)
        print("listen failed=\(failed) from the last sound to the action ms median=\(median(times))")
        return failed == 0
    }
    /// Says one phrase after the other to whatever is in front, and prints what became of each. Apps that were
    /// not open before are closed again.
    func tell(_ list: String) async -> Bool {
        guard await Check.ready(s) else { return false }
        func open() -> [NSRunningApplication] {
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        }
        let before = Set(open().map(\.processIdentifier))
        defer { for app in open() where !before.contains(app.processIdentifier) { app.terminate() } }
        for q in list.components(separatedBy: "|") {
            flow.warm()
            // About as long as it takes to say it.
            await Check.pause(2.5)
            let start = now()
            flow.submit(q, spoken: true)
            await rest()
            let ms = Int((flow.acted - start) * 1000)
            var said = flow.message
            if flow.ticket != nil {
                flow.confirm()
                await rest()
                said += " → 确定 → " + flow.message
            }
            await Check.pause(0.7)
            let w = try? await s.hands.look(fresh: true, wide: false)
            let on = (w?.snapshot.elements ?? []).filter { $0.state == "selected" && !$0.label.isEmpty }
            print(
                "tell 「\(q)」 → \(said)\(ms > 0 ? " in \(ms) ms" : "")   now \(w?.front?.label ?? "?")「\(w?.snapshot.title ?? "")」 \(on.prefix(3).map(\.label).joined(separator: ", "))"
            )
        }
        return true
    }
    /// Looking up a player and the last game, the way somebody would ask a person to. The site was never seen
    /// while the instructions for the model were written.
    func story(_ player: String) async -> Bool {
        guard await Check.ready(s) else { return false }
        var failed = 0
        func scene() async -> Core.Scene? {
            (try? await s.hands.look(fresh: true, wide: false)).map { Core.Scene($0) }
        }
        @discardableResult func ask(_ q: String, _ test: (Core.Scene) -> Bool) async -> Bool {
            flow.warm()
            await Check.pause(2.5)
            let start = now()
            flow.submit(q, spoken: true)
            await rest()
            let ms = Int((flow.acted - start) * 1000)
            let trace = await s.hands.desktop.trace
            var ok = false
            for _ in 0..<40 where !ok {
                if let now = await scene(), test(now) { ok = true } else { await Check.pause(0.25) }
            }
            if !ok { failed += 1 }
            print("\(ok ? "ok  " : "FAIL") story 「\(q)」 → \(flow.message) in \(ms) ms")
            if !ok, let now = await scene() { print("trace: \(trace)\nSCREEN\n" + now.text) }
            await Check.pause(2)
            return ok
        }
        let name = player.split(separator: "#")[0].trimmingCharacters(in: .whitespaces)
        func titled(_ s: Core.Scene, _ who: String) -> Bool {
            let title = s.text.prefix { $0 != "\n" }.lowercased()
            return title.contains("「" + who.lowercased())
                && ["召唤师", "summoner"].contains(where: title.contains)
        }
        await ask("打开 op.gg 网站") { $0.text.contains("OP.GG") }
        guard await ask("搜索 \(player)", { titled($0, name) }) else { return false }
        await ask("往下滑") { _ in flow.message.hasSuffix("✓") }
        await ask("打开第一局的详情看看") { now in
            ["Hide More", "队伍分析", "Team analysis"].contains(where: now.text.contains)
        }
        // A game lists the two teams next to each other, so an opponent is in the other column.
        let links = ((try? await s.hands.look(fresh: true, wide: false))?.snapshot.elements ?? []).filter {
            $0.kind == .link && $0.label.count > 3
        }
        let own = links.first { $0.label.lowercased().hasSuffix(name.lowercased()) }
        let other = links.first { e in
            guard let own else { return false }
            return abs(e.rect.minY - own.rect.minY) < 90
                && (40..<200).contains(abs(e.rect.minX - own.rect.minX))
                && abs(e.rect.width - own.rect.width) < 4 && e.label.split(separator: " ").count == 2
        }
        guard let other = other?.label.split(separator: " ").last.map(String.init) else {
            print("FAIL story no opponents, failed=\(failed + 1)")
            return false
        }
        await ask("点一下\(other)") { titled($0, String(other.prefix(5))) }
        await ask("回到\(name)那个标签页") { titled($0, name) }
        print("story failed=\(failed)")
        return failed == 0
    }
}
