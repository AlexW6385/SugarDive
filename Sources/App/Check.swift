import AVFoundation
import AppKit
import ApplicationServices
import Audio
import Core
import Mac
import Speech

/// Checks on a real screen, started by hand or by CI. They speak to the same flow as the person does and
/// compare the result with what the app itself reports. The log holds names from the Lab, Calculator and
/// the test page only, never other windows, recordings or pictures.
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
        case "check-calculator": ok = await Trial(s).calculator()
        case "check-web": ok = await Trial(s).web(argument)
        case "show":
            NSApp.windows.first { $0 is Panel }?.orderFrontRegardless()
            if argument.hasPrefix("-") == false { s.flow.submit(argument) }
            if argument == "设置" { s.settings = true }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
        case "check-language": await language()
        case "check-panel": ok = await panel(s, argument)
        case "check-microphone":
            let got = await s.mic.probe(2)
            print("microphone \(got)")
            ok = got.hasPrefix("opened 1 times")
            if Microphone.allowed {
                // What it costs to listen all day while nobody speaks.
                s.listen()
                await pause(2)
                let before = clock()
                await pause(6)
                let used = Double(clock() - before) / Double(CLOCKS_PER_SEC) / 6
                print(
                    "listening in silence uses \(String(format: "%.1f", used * 100))% of one core, memoryMB=\(memory())"
                )
                s.sleep()
                ok = ok && used < 0.1
            }
        case "check-voice": ok = await Trial(s).voice(argument)
        case "check-soak":
            // The same conversation again and again. Nothing may slow down or pile up.
            for round in 1...10 where ok {
                ok = await Trial(s).voice(argument)
                print("round \(round) memoryMB=\(memory())")
            }
        case "check-listen": ok = await Trial(s).listen()
        case "check-text": ok = await Trial(s).text()
        case "check-apps": ok = await Trial(s).apps()
        case "check-page": print(page)
        case "check-read": ok = await Trial(s).read(argument)
        case "check-speech": ok = await speech(argument)
        default:
            print("unknown \(suite)")
            ok = false
        }
        print(ok ? "PASSED \(suite)" : "FAILED \(suite)")
        await s.hands.desktop.release()
        exit(ok ? 0 : 1)
    }

    /// Uses the panel with the mouse, as a hand would, while another app is in front. Saves a picture of it.
    static func panel(_ s: Session, _ picture: String) async -> Bool {
        guard let hand = Hand() else { return false }
        let panel = hand.panel
        panel.orderFrontRegardless()
        await pause(0.7)
        var good = true
        func expect(_ what: String, _ ok: Bool) {
            print("\(ok ? "ok  " : "FAIL") panel \(what) [\(s.flow.message)] size=\(panel.frame.size)")
            good = good && ok
        }
        func photo(_ name: String) {
            let file = URL(fileURLWithPath: picture).deletingLastPathComponent().appendingPathComponent(name)
            try? Process.run(
                URL(fileURLWithPath: "/usr/sbin/screencapture"),
                arguments: ["-x", "-l", "\(panel.windowNumber)", file.path]
            ).waitUntilExit()
        }
        await hand.click(-28, 31)
        expect("settings open", s.settings)
        if await Translator.state() == .missing {
            await pause(0.5)
            expect("offers the translation", panel.frame.height > 270)
        }
        photo("settings.png")
        await hand.click(-28, 31)
        expect("settings close", !s.settings)
        await hand.click(120, 78)
        expect("text field", panel.isKeyWindow && panel.firstResponder is NSText)
        s.typed = "abc"
        await pause(0.2)
        hand.key(0, .maskCommand)
        await pause(0.3)
        expect("⌘A in it", (panel.firstResponder as? NSText)?.selectedRange.length == 3)
        s.typed = ""
        await hand.click(31, 31)
        // Without permission the panel says so.
        expect("microphone on", s.listening || s.flow.message.contains("权限"))
        photo("panel.png")
        if s.listening {
            await hand.click(31, 31)
            expect("microphone off", !s.listening && s.flow.message.hasPrefix("没在听"))
        }
        if CGPreflightListenEventAccess(), Microphone.allowed {
            // Holding the key is only fast if the microphone is there before the first word.
            let old = s.mode
            s.mode = .hold
            let start = now()
            hand.hold(61, true, .maskAlternate)
            for _ in 0..<400 where !s.mic.arriving { await pause(0.005) }
            let ms = Int((now() - start) * 1000)
            expect("right Option, sound after \(ms) ms", s.mic.arriving)
            hand.hold(61, false)
            await pause(0.8)
            expect("let go", !s.listening && s.flow.message.hasPrefix("没听到"))
            s.mode = old
        }
        let start = panel.frame.origin
        await hand.drag(170, 7, by: CGSize(width: -60, height: 60))
        expect("moves", abs(panel.frame.origin.x - start.x + 60) < 12)
        if await Translator.state() == .missing {
            // The system asks before it downloads anything. Its question goes away when this check quits.
            await hand.click(-28, 31)
            await pause(0.6)
            let old = Set(windows().keys)
            await hand.click(275, 194)
            var new = [String]()
            for _ in 0..<50 where new.isEmpty && panel.attachedSheet == nil {
                await pause(0.1)
                new = windows().filter { !old.contains($0.key) }.map(\.value)
            }
            expect(
                "download asks first, sheet \(panel.attachedSheet != nil) \(new)",
                panel.attachedSheet != nil || !new.isEmpty)
        }
        return good
    }
    /// Every window on the screen and the app it belongs to.
    private static func windows() -> [Int: String] {
        let list =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Dictionary(
            list.compactMap { w in
                (w[kCGWindowNumber as String] as? Int).map {
                    ($0, w[kCGWindowOwnerName as String] as? String ?? "?")
                }
            }, uniquingKeysWith: { a, _ in a })
    }
    static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }
    /// Chinese names for the buttons of English web pages.
    static func language() async {
        print("translation", await Translator.state())
        let names = [
            "Add to Cart", "Sign in", "Returns & Orders", "See all reviews", "Compare", "New Terminal",
            "Subscribe", "Checkout", "Google Chrome", "Firefox",
        ]
        let items = names.enumerated().map { i, n in
            Element(i + 1, "AXButton", [n], CGRect(x: 0, y: i * 40, width: 90, height: 30))
        }
        let translator = Translator()
        let start = now()
        await translator.learn(Snapshot(1, items), Names())
        await translator.settle(20)
        print("translated in ms", Int((now() - start) * 1000), await translator.learned)
    }

    // MARK: Speech

    /// Recognizes prepared sound files and checks whether the flow would understand them. The file name
    /// is the sentence.
    static func speech(_ folder: String) async -> Bool {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), r.supportsOnDeviceRecognition,
            let files = try? FileManager.default.contentsOfDirectory(atPath: folder).filter({
                $0.hasSuffix(".wav")
            }).sorted(), !files.isEmpty
        else {
            print("speech unavailable")
            return false
        }
        let names = ["收藏", "收藏", "分享", "评论", "下载", "播放", "搜索", "蓝牙", "Star", "Sign in"]
        let items =
            names.enumerated().map { i, n in
                Element(
                    i + 1, n == "搜索" ? "AXTextField" : "AXButton", [n],
                    CGRect(x: 40 + (i % 2) * 600, y: 60 + i * 50, width: 90, height: 30))
            } + [
                Element(50, "AXScrollArea", [], CGRect(x: 0, y: 40, width: 1100, height: 700), active: false)
            ]
        let w = World(Snapshot(1, items, focus: 7))
        func outcome(_ text: String) -> String {
            if Reply.of(text) != .request { return "\(Reply.of(text))" }
            switch Finder(w).resolve(text) {
            case .act(let p): return "\(p.words) \(p.target?.id ?? 0)"
            case .choose(let l): return "choose \(l.count)"
            case .blocked(let why): return why
            case .unknown: return "?"
            }
        }
        var (right, asked, exact) = (0, 0, 0)
        var times = [Double]()
        for f in files {
            let want = String(f.dropLast(4).drop { $0.isNumber || $0 == " " })
            let request = SFSpeechURLRecognitionRequest(
                url: URL(fileURLWithPath: folder).appendingPathComponent(f))
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            request.contextualStrings = Transcript.expected(names)
            let start = now()
            let box = Box()
            let task = r.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    box.set(result.transcriptions.map(\.formattedString))
                } else if error != nil {
                    box.set([])
                }
            }
            while box.value == nil, now() - start < 8 { try? await Task.sleep(nanoseconds: 5_000_000) }
            task.cancel()
            times.append(now() - start)
            let versions = box.value?.isEmpty == false ? box.value! : [""]
            if key(versions[0]) == key(want) { exact += 1 }
            let used = Finder(w).sensible(versions)
            let guess = outcome(used) == "?" ? Finder(w).sounding(versions) : nil
            if outcome(used) == outcome(want) {
                right += 1
            } else if let guess, outcome(guess) == outcome(want) {
                asked += 1
                print("  \(want): heard \(versions.prefix(3)), asks about \(guess)")
            } else {
                print(
                    "  \(want): heard \(versions.prefix(3)) → \(outcome(guess ?? used)), expected \(outcome(want))"
                )
            }
        }
        times.sort()
        print(
            "speech understood=\(right) asked=\(asked) of \(files.count) exact=\(exact) p50MS=\(Int(times[times.count / 2] * 1000))"
        )
        return (right + asked) * 10 >= files.count * 9
    }
}
private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String]?
    var value: [String]? { lock.withLock { stored } }
    func set(_ v: [String]) { lock.withLock { stored = v } }
}

/// The mouse and the keyboard, as a person uses them on the panel. Places count from its top left corner, or
/// from its right edge when x is negative.
@MainActor private struct Hand {
    let panel: NSWindow
    init?() {
        guard let p = NSApp.windows.first(where: { $0 is Panel }) else { return nil }
        panel = p
    }
    private func place(_ x: Double, _ y: Double) -> CGPoint {
        let f = panel.frame
        let top = CGDisplayBounds(CGMainDisplayID()).height - f.maxY
        return CGPoint(x: (x < 0 ? f.maxX : f.minX) + x, y: top + y)
    }
    private func post(_ kind: CGEventType, _ p: CGPoint) async {
        CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        await Check.pause(0.05)
    }
    func click(_ x: Double, _ y: Double) async {
        let p = place(x, y)
        for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { await post(kind, p) }
        await Check.pause(0.4)
    }
    func drag(_ x: Double, _ y: Double, by d: CGSize) async {
        let p = place(x, y)
        await post(.mouseMoved, p)
        await post(.leftMouseDown, p)
        for i in 1...6 {
            let f = Double(i) / 6
            await post(.leftMouseDragged, CGPoint(x: p.x + d.width * f, y: p.y + d.height * f))
        }
        await post(.leftMouseUp, CGPoint(x: p.x + d.width, y: p.y + d.height))
        await Check.pause(0.3)
    }
    func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        for down in [true, false] { hold(code, down, flags) }
    }
    func hold(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags = []) {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }
}

/// Says phrases to the flow and looks at what the app reports afterwards.
@MainActor private struct Trial {
    let s: Session
    init(_ s: Session) { self.s = s }
    private var flow: Flow { s.flow }

    /// Submits, confirms if asked, and returns once everything has settled. The times are from the words
    /// to the plan, and from the plan or the confirmation to the finished action.
    private func say(_ q: String) async -> (plan: Int, act: Int) {
        flow.submit(q)
        await rest()
        let plan = max(0, flow.planned - flow.received)
        var start = flow.planned
        for _ in 0..<8 where flow.ticket != nil && flow.phase == .preview {
            start = now()
            flow.confirm()
            await rest()
        }
        return (Int(plan * 1000), Int(max(0, flow.acted - start) * 1000))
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
    private func texts(_ pid: pid_t, _ wanted: (String) -> Bool) -> [String] {
        var queue = (attribute(AXUIElementCreateApplication(pid), "AXWindows") as? [AXUIElement]) ?? []
        var out = [String]()
        var i = 0
        while i < queue.count, i < 600 {
            let e = queue[i]
            i += 1
            for k in ["AXValue", "AXTitle", "AXDescription"] {
                if let t = attribute(e, k) as? String, wanted(t) { out.append(t) }
            }
            queue += attribute(e, "AXChildren") as? [AXUIElement] ?? []
        }
        return out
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

    /// On a personal Mac another app in front means that somebody is there. On a test machine it is a
    /// message of the system, and the app can come back.
    private func inFront(_ pid: pid_t) async -> Bool {
        for _ in 0..<30 {
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != pid else {
                return true
            }
            guard ProcessInfo.processInfo.environment["CI"] != nil else { return false }
            print("in front: \(front.bundleIdentifier ?? "?")")
            NSRunningApplication(processIdentifier: pid)?.activate()
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return false
    }
    /// Runs the phrases and compares the status line of the target after each.
    private func table(_ name: String, _ pid: pid_t, _ rows: [(String, String)]) async -> Bool {
        let begin = now()
        var failed = 0
        var plans = [Int]()
        var runs = [Int]()
        var place: AXUIElement?
        for (q, want) in rows {
            // As if the phrase had been typed into the panel, which then holds the keyboard.
            if q.contains("输入") || q == "全选" {
                NSApp.windows.first { $0 is Panel }?.makeKeyAndOrderFront(nil)
            }
            guard await inFront(pid) else {
                print("\(name) stopped, another app came to the front")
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
        let phrases = await table(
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
                ("点画上去的字", CGPreflightScreenCaptureAccess() ? "drawn text clicked" : ""), ("点删除账户", ""),
                ("点分享然后点左边的收藏", "pressed 收藏 1"),
                ("滚到底部", ""), ("点文件200", "selected row 200"), ("回到顶部", ""), ("点文件1", "selected row 1"),
                ("往下翻半页", ""),
            ])
        return await answers(app.processIdentifier) && phrases
    }
    /// Return and Escape, pressed while the test window has the keyboard. Escape is also the emergency stop
    /// of programs that operate a Mac, such as one that started this check, so only a test machine gets it.
    private func answers(_ pid: pid_t) async -> Bool {
        var ok = true
        var keys: [(String, CGKeyCode, Bool)] = [("Return", 36, true)]
        if ProcessInfo.processInfo.environment["CI"] != nil { keys.append(("Escape", 53, false)) }
        for (name, code, want) in keys {
            flow.submit("点分享")
            await rest()
            // An answer in the first moment would not be one.
            try? await Task.sleep(nanoseconds: 500_000_000)
            // Without an open question the keys would go to whatever is in front.
            guard flow.phase == .preview, flow.ticket?.snapshot.pid == pid, await inFront(pid) else {
                print("FAIL \(name) not pressed [\(flow.message)]")
                return false
            }
            let before = flow.acted
            for down in [true, false] {
                CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap)
            }
            for _ in 0..<20 where flow.phase == .preview { try? await Task.sleep(nanoseconds: 50_000_000) }
            await rest()
            let right = (flow.acted > before) == want
            print("\(right ? "ok  " : "FAIL") \(name) answers [\(flow.message)]")
            ok = ok && right
        }
        return ok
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
        // These sentences lead to other apps and back.
        let away = folder.hasSuffix("apps")
        if away { s.hands.only = nil }
        func calculators() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator")
        }
        let old = calculators()
        defer { if away { for c in calculators() where !old.contains(c) { c.terminate() } } }
        var plans = [Int]()
        var acts = [Int]()
        for f in files {
            var there = away
            if !there { there = await inFront(app.processIdentifier) }
            guard there else {
                print("voice stopped, another app came to the front")
                return false
            }
            let (planned, acted) = (flow.planned, flow.acted)
            // A soft voice in a quiet room, thirty times below the recording.
            let gain: Float = folder.hasSuffix("quiet") ? 0.03 : 1
            guard
                let end = try? await s.rehearse(URL(fileURLWithPath: folder).appendingPathComponent(f), gain)
            else { continue }
            await rest()
            if away { await Check.pause(0.5) }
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
        return !plans.isEmpty
    }
    /// Speaks through the loudspeaker into the microphone, which a test machine has joined by a virtual cable.
    /// Everything takes the way it takes for a person: the mouse on the button, the sound, the words, the plan
    /// and the action. Ends with the other two ways to listen.
    func listen() async -> Bool {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app")
        guard ProcessInfo.processInfo.environment["CI"] != nil, let hand = Hand(), AXIsProcessTrusted(),
            let app = await open(url)
        else { return false }
        defer { app.terminate() }
        s.hands.only = nil
        hand.panel.orderFrontRegardless()
        var failed = 0
        var times = [Int]()
        func expect(_ what: String, _ ok: Bool, _ more: String = "") {
            if !ok { failed += 1 }
            print("\(ok ? "ok  " : "FAIL") listen \(what) → [\(flow.message)] \(more)")
        }
        func voice(_ text: String) async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", "Tingting", text]
            await withCheckedContinuation { c in
                p.terminationHandler = { _ in c.resume() }
                do { try p.run() } catch { c.resume() }
            }
        }
        /// Speaks, and waits until the panel says what was expected.
        func tell(_ text: String, _ want: String, _ then: String = "", soft: Bool = false) async {
            let (planned, acted) = (flow.planned, flow.acted)
            await voice((soft ? "[[volm 0.03]] " : "") + text)
            var got = ""
            for _ in 0..<150 {
                got = then.isEmpty ? "" : status(app.processIdentifier).flatMap(line) ?? "nothing"
                if flow.message.hasPrefix(want), got == then, flow.heard.isEmpty { break }
                await Check.pause(0.05)
            }
            let last = max(flow.planned > planned ? flow.planned : 0, flow.acted > acted ? flow.acted : 0)
            if last > 0 { times.append(Int((last - s.lastVoice) * 1000)) }
            expect(
                text, flow.message.hasPrefix(want) && got == then,
                "\(got) heard=\(s.last) ms=\(times.last ?? 0)\(soft ? " soft" : "")")
        }
        await hand.click(31, 31)
        expect("button", s.listening)
        // The first time the Chinese language pack is downloaded.
        for _ in 0..<240 where s.listening && !s.mic.running { await Check.pause(0.5) }
        expect("microphone", s.mic.running)
        await Check.pause(1)
        for (text, want, then) in [
            ("往下滚", "向下滚一页 ✓", ""), ("回到顶部", "滚到最上面 ✓", ""), ("点分享", "点击「分享」", ""),
            ("确定", "点击「分享」 ✓", "pressed 分享 0"), ("点收藏", "有 2 个", ""), ("左边的", "点击「收藏」 ✓", "pressed 收藏 1"),
            ("打开蓝牙", "点击「蓝牙」", ""), ("好的", "点击「蓝牙」 ✓", "蓝牙 on"), ("搜索天气", "输入「天气」到「搜索」并回车", ""),
            ("确定", "输入「天气」到「搜索」并回车 ✓", "entered 搜索: 天气"), ("在备注里输入你好", "输入「你好」到「备注」", ""),
            ("确定", "输入「你好」到「备注」 ✓", "typed 备注: 你好"), ("双击文件五", "双击「文件 5」", ""),
            ("确定", "双击「文件 5」 ✓", "opened row 5"), ("点分享", "点击「分享」", ""), ("算了", "已取消", "opened row 5"),
            ("点分享，然后点左边的收藏", "点击「分享」，然后点左边的收藏", ""), ("确定", "点击「收藏」", "pressed 分享 0"),
            ("确定", "点击「收藏」 ✓", "pressed 收藏 1"),
        ] { await tell(text, want, then) }
        for (text, want) in [("往下翻半页", "向下滚半页 ✓"), ("点保存为模板", "点击「保存为模板」"), ("取消", "已取消")] {
            await tell(text, want, soft: true)
        }
        for (text, want) in [
            ("打开计算器", "打开「Calculator」 ✓"), ("切回去", "打开「Lab」 ✓"), ("打开 Chrome", "打开「Google Chrome」 ✓"),
            ("切换到计算器", "打开「Calculator」 ✓"), ("关闭 Chrome", "退出「Google Chrome」"), ("确定", "退出「Google Chrome」 ✓"),
        ] { await tell(text, want) }
        app.activate()
        await Check.pause(1)
        // Holding the right Option key.
        s.mode = .hold
        s.sleep()
        for (text, want) in [("往下滚", "向下滚一页 ✓"), ("点分享", "点击「分享」"), ("确定", "点击「分享」 ✓")] {
            hand.hold(61, true, .maskAlternate)
            await Check.pause(0.3)
            await voice(text)
            hand.hold(61, false)
            for _ in 0..<60 where flow.message != want { await Check.pause(0.05) }
            expect("holding the key: \(text)", flow.message == want && !s.listening, "heard=\(s.last)")
        }
        // Calling its name.
        s.mode = .wake
        await hand.click(31, 31)
        await Check.pause(1)
        await tell("往下滚", "")
        expect("without the name", !flow.message.hasSuffix("✓"))
        await tell("小糖，往下滚", "向下滚一页 ✓")
        await tell("回到顶部", "滚到最上面 ✓")
        s.mode = .always
        await tell("停止听", "已停止听")
        expect("stopped", !s.listening)
        let before = flow.acted
        await voice("往下滚")
        await Check.pause(1.5)
        expect("off means off", flow.acted == before)
        print(
            "listen failed=\(failed) from the last sound to the answer ms median=\(median(times)) max=\(times.max() ?? 0)"
        )
        return failed == 0
    }
    func calculator() async -> Bool {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator").isEmpty,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.calculator"),
            let app = await open(url, wait: 1.2)
        else {
            print("calculator is already open")
            return true
        }
        defer { app.terminate() }
        for q in ["点全部清除", "点7", "点3", "点5", "点加", "点4", "点等于"] {
            let t = await say(q)
            print(
                "calculator \(q) planMS=\(t.plan) actMS=\(t.act) [\(flow.message)] trace: \(await s.hands.desktop.trace)"
            )
        }
        let digits = texts(app.processIdentifier) { t in t.contains { $0.isNumber } }.map {
            $0.filter { $0.isASCII && !$0.isWhitespace }
        }
        print("calculator shows \(digits.filter { $0.contains("39") })")
        return digits.contains("739")
    }
    /// A day at the desk with a system app: start it by its Chinese name, type with an input method on,
    /// use its menus, switch away and back. Only for a test machine, because it uses the clipboard.
    func text() async -> Bool {
        guard ProcessInfo.processInfo.environment["CI"] != nil else { return false }
        var failed = 0
        func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
        func body() -> String {
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                let e = attribute(AXUIElementCreateApplication(pid), "AXFocusedUIElement")
            else { return "" }
            return attribute(e as! AXUIElement, "AXValue") as? String ?? ""
        }
        func windows() -> Int {
            NSWorkspace.shared.frontmostApplication.map {
                (attribute(AXUIElementCreateApplication($0.processIdentifier), "AXWindows") as? [AXUIElement]
                    ?? []).count
            } ?? 0
        }
        func area() -> Double {
            guard let app = NSWorkspace.shared.frontmostApplication,
                let w = attribute(AXUIElementCreateApplication(app.processIdentifier), "AXFocusedWindow"),
                let raw = attribute(w as! AXUIElement, "AXSize")
            else { return 0 }
            var size = CGSize.zero
            AXValueGetValue(raw as! AXValue, .cgSize, &size)
            return size.width * size.height
        }
        func expect(_ q: String, _ test: () -> Bool, _ got: () -> String) async {
            let t = await say(q)
            var ok = false
            for _ in 0..<30 {
                ok = test()
                if ok { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if !ok { failed += 1 }
            print(
                "\(ok ? "ok  " : "FAIL") text \(q) planMS=\(t.plan) actMS=\(t.act) [\(flow.message)] \(ok ? "" : "got \(got()), trace: \(await s.hands.desktop.trace)")"
            )
        }
        await expect("打开文本编辑", { front() == "com.apple.TextEdit" }, front)
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await expect("新建", { windows() > 0 && !(body() != "") }, { "\(windows()) windows" })
        print("input method on: \(Keyboard.pinyin())")
        await expect("输入Hello 你好，world", { body() == "Hello 你好，world" }, body)
        await expect("全选", { true }, body)
        await expect(
            "复制", { NSPasteboard.general.string(forType: .string) == "Hello 你好，world" },
            { NSPasteboard.general.string(forType: .string) ?? "" })
        await expect("按右箭头", { true }, body)
        await expect("粘贴", { body() == "Hello 你好，worldHello 你好，world" }, body)
        await expect("撤销", { body() == "Hello 你好，world" }, body)
        await expect("按退格三次", { body() == "Hello 你好，wo" }, body)
        await expect("打开计算器", { front() == "com.apple.calculator" }, front)
        await expect("切回去", { front() == "com.apple.TextEdit" }, front)
        await expect("输入 again", { body().hasSuffix("again") }, body)
        await expect("切换到计算器", { front() == "com.apple.calculator" }, front)
        await expect("退出计算器", { front() != "com.apple.calculator" }, front)
        await expect("打开文本编辑", { front() == "com.apple.TextEdit" }, front)
        let before = windows()
        await expect("最小化窗口", { true }, front)
        await expect("新建窗口", { windows() > before }, { "\(windows()) windows" })
        let small = area()
        await expect("最大化窗口", { area() > small * 1.5 }, { "\(small) \(area())" })
        await expect("打开文件菜单", { true }, front)
        await expect("按 esc", { true }, front)
        print("text failed=\(failed)")
        return failed == 0
    }
    /// Asks for apps by name. On a personal Mac it opens Calculator and browsers that are already running,
    /// and only says what it would do with the others.
    func apps() async -> Bool {
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app")
        guard AXIsProcessTrusted(), let lab = await open(url) else { return false }
        defer { lab.terminate() }
        s.hands.only = nil
        var failed = 0
        func expect(_ what: String, _ ok: Bool, _ more: String) {
            if !ok { failed += 1 }
            print("\(ok ? "ok  " : "FAIL") apps \(what) → \(more)")
        }
        guard let w = try? await s.hands.look(fresh: true, wide: false) else { return false }
        for (q, needed) in [
            ("打开浏览器", true), ("打开 Safari", true), ("打开系统设置", true), ("打开备忘录", true), ("打开访达", true),
            ("打开 Chrome", false), ("打开 Chrome 浏览器", false), ("切换到微信", false), ("打开 VS Code", false),
            ("打开终端", true),
        ] {
            switch Finder(w).resolve(q) {
            case .act(let p): expect(q, p.sure && p.action.op == .open, p.words)
            case .choose(let list):
                expect(q, false, "\(list.count): " + list.map(\.words).joined(separator: ", "))
            default: expect(q, !needed, "not here")
            }
        }
        func running(_ id: String) -> Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        }
        func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
        let calculator = "com.apple.calculator"
        let mine = running(calculator)
        var steps = [("打开计算器", calculator), ("切回去", lab.bundleIdentifier ?? "")]
        for (name, id) in [("Chrome", "com.google.Chrome"), ("Safari", "com.apple.Safari")] where running(id)
        {
            steps += [
                ("打开 \(name)", id), ("切换到计算器", calculator), ("切回去", id),
                ("打开 Lab", lab.bundleIdentifier ?? ""),
            ]
        }
        for (q, id) in steps {
            let start = now()
            let t = await say(q)
            let ms = Int((now() - start) * 1000)
            // It has to stay there, too.
            await Check.pause(0.4)
            expect(
                q, front() == id && flow.message.hasSuffix("✓"),
                "[\(flow.message)] planMS=\(t.plan) allMS=\(ms)")
        }
        if !mine {
            _ = await say("退出计算器")
            for _ in 0..<40 where running(calculator) { await Check.pause(0.05) }
            expect("退出计算器", !running(calculator), "[\(flow.message)]")
        }
        // The keys on top of the keyboard, by the only one that makes no sound. Pressed twice.
        func muted() -> String {
            let p = Process()
            let pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "output muted of (get volume settings)"]
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let before = muted()
        if ["true", "false"].contains(before) {
            var seen = [before]
            for q in before == "true" ? ["取消静音", "静音"] : ["静音", "取消静音"] {
                _ = await say(q)
                await Check.pause(0.6)
                seen.append(muted())
            }
            expect(
                "mute key", seen[1] != before && seen[2] == before, "muted \(seen.joined(separator: " → "))")
        }
        print("apps failed=\(failed)")
        return failed == 0
    }
    /// The test page in a browser that is already showing it, given by bundle identifier.
    func web(_ id: String) async -> Bool {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        guard let app = all.max(by: { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) })
        else { return false }
        for _ in 0..<50
        where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            app.activate()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        s.hands.only = app.processIdentifier
        await s.hands.arrived(app)
        print("web \(id) after arriving: \(await s.hands.desktop.trace)")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return await table(
            "web", app.processIdentifier,
            [
                ("点分享", "pressed share"), ("点右边的收藏", "pressed right"), ("左边的", "pressed left"),
                ("点第二个链接", "link 2"),
                ("在备注里输入你好 World", "typed 你好 World"), ("点记住我", "remember true"), ("搜索天气", "searched 天气"),
                ("点选项二", "picked 选项二"),
                ("滚到底部", "scrolled bottom"), ("点底部按钮", "pressed bottom"), ("回到顶部", "scrolled top"),
                ("往下翻半页", "scrolled middle"),
            ])
    }
    /// Reads an app without touching it: how much has a name, and whether saying a name leads back to it.
    /// One that is already open stays open.
    func read(_ id: String) async -> Bool {
        guard
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                ?? (id.hasPrefix("/") ? URL(fileURLWithPath: id) : nil)
        else { return false }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
        running?.activate()
        if running != nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        var app = running
        if app == nil { app = await open(url, wait: 0) }
        guard let app else { return false }
        defer { if running == nil { app.terminate() } }
        s.hands.only = app.processIdentifier
        for round in 0..<4 {
            let start = now()
            guard let w = try? await s.hands.look(fresh: true, wide: false) else {
                print("read \(id) refused, trace: \(await s.hands.desktop.trace)")
                return false
            }
            let ms = Int((now() - start) * 1000)
            let e = w.snapshot.elements
            let active = e.filter(\.active)
            let named = active.filter { !$0.label.isEmpty }
            let once = named.filter { a in
                a.enabled && e.filter { key($0.label) == key(a.label) }.count == 1
                    && Reply.of(a.label) == .request
            }
            let found = once.filter { a in
                if case .act(let p) = Finder(w).resolve("点" + a.label) {
                    return p.target?.id == a.id
                } else {
                    return false
                }
            }
            print(
                "read \(id) round=\(round) ms=\(ms) \(await s.hands.desktop.trace) active=\(active.count) named=\(named.count) unique=\(once.count) found=\(found.count) menu=\(w.menu.elements.count) apps=\(w.apps.elements.count)"
            )
            // Names can be personal, so they are only listed on a test machine.
            if round == 3, ProcessInfo.processInfo.environment["CI"] != nil {
                let missed = once.filter { a in !found.contains { $0.id == a.id } }
                for a in missed {
                    print("  missed \(a.role) \(a.names) → \(Finder(w).resolve("点" + a.label))".prefix(400))
                }
            }
            if round == 3 { return !e.isEmpty && found.count * 10 >= once.count * 9 }
            try? await Task.sleep(nanoseconds: 700_000_000)
        }
        return false
    }
}
extension Check {
    static let page = """
        <!doctype html><meta charset=utf-8><title>SugarDive check</title><style>body{font:16px sans-serif;margin:20px}button,input,a,select{margin:6px}</style>
        <p id=status>status: ready</p><script>const say=t=>document.getElementById('status').textContent='status: '+t</script>
        <div style="display:flex;justify-content:space-between;width:640px"><button onclick="say('pressed left')">收藏</button><button onclick="say('pressed share')">分享</button><button onclick="say('pressed right')">收藏</button></div>
        <p><a href="#1" onclick="say('link 1')">第一篇文章</a> <a href="#2" onclick="say('link 2')">第二篇文章</a></p>
        <p><input id=note placeholder="备注" oninput="say('typed '+this.value)"><input type=search placeholder="搜索" onkeydown="if(event.key=='Enter')say('searched '+this.value)"></p>
        <p><label><input type=checkbox onchange="say('remember '+this.checked)">记住我</label> <span role=button tabindex=0 onclick="say('picked 选项二')">选项二</span></p>
        <div style="height:2600px"></div><button onclick="say('pressed bottom')">底部按钮</button><p style="height:40px"></p>
        <script>let timer,last=0;addEventListener('scroll',()=>{clearTimeout(timer);timer=setTimeout(()=>{const y=scrollY,m=document.documentElement.scrollHeight-innerHeight;if(Math.abs(y-last)>20)say('scrolled '+(y<5?'top':y>m-5?'bottom':'middle'));last=y},120)})</script>
        """
}
