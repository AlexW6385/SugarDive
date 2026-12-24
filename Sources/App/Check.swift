import AVFoundation
import AppKit
import ApplicationServices
import Audio
import Core
import Inference
import Mac
import Speech

/// The tests on a real screen. A file lists what somebody would say, one thing after the other, and what the
/// screen should show then. When it does not, everything that is needed to find the reason is printed.
@MainActor enum Check {
    static func status() {
        print(
            "accessibility=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess()) input=\(CGPreflightListenEventAccess()) microphone=\(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) speech=\(SFSpeechRecognizer.authorizationStatus() == .authorized)"
        )
    }
    static func run(_ arguments: [String], _ s: Session) async {
        setvbuf(stdout, nil, _IONBF, 0)
        // Another one would hear the same words, and its card lies in the same place.
        let me = NSRunningApplication.current
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: me.bundleIdentifier ?? "")
        where other != me { other.terminate() }
        await s.hands.prepare()
        var ok = true
        switch arguments[0] {
        case "--permissions": status()
        case "--asr" where arguments.count == 2: ok = await SpeechBenchmark.run(arguments[1])
        case "--request":
            _ = await Microphone.request()
            Permission.accessibility()
            _ = CGRequestListenEventAccess()
            _ = CGRequestScreenCaptureAccess()
            status()
        case "--pairs" where arguments.count >= 2: ok = await pairs(arguments[1], s)
        case "--first-start" where arguments.count >= 2: ok = await firstStart(arguments[1], s)
        case "--test" where arguments.count >= 3:
            ok = await Trial(s, aloud: arguments[2] == "aloud", player: arguments.dropFirst(3).first ?? "")
                .run(arguments[1])
        default:
            print("unknown \(arguments)")
            ok = false
        }
        print(ok ? "PASSED" : "FAILED")
        await s.hands.desktop.release()
        s.engine.stop()
        exit(ok ? 0 : 1)
    }
    private struct Pair: Decodable { let zh: String, en: String, zhScore: Float, enScore: Float, want: [String] }
    /// Whether the model does better with both transcripts or with the one of the surer recognizer.
    private static func pairs(_ file: String, _ s: Session) async -> Bool {
        guard let data = FileManager.default.contents(atPath: file),
            let list = try? JSONDecoder().decode([Pair].self, from: data)
        else { return false }
        var n = 0
        func add(_ role: String, _ names: [String]) -> [Element] {
            names.map { name in
                n += 1
                return Element(n, role, [name], CGRect(x: 40 + n % 6 * 180, y: 40 + n / 6 * 60, width: 120, height: 30),
                    active: role != "AXStaticText")
            }
        }
        let window =
            add("AXButton", ["Back", "Reload", "Share", "收藏", "Pause", "Next", "Mute", "全屏"])
            + add("AXTextField", ["搜索"]) + add("AXLink", ["黑洞到底是什么", "十分钟看懂相对论", "首页", "历史记录"])
            + add("AXStaticText", ["何同学做了一张桌子", "12 万次播放"])
        let apps = Index(
            ["Google Chrome", "Safari", "Claude", "Notion", "Music", "WeChat"].enumerated().map {
                Element(500 + $0, "app", [$1], state: "running", place: .app)
            })
        var shot = Snapshot(1, window)
        shot.title = "哔哩哔哩"
        let scene = Scene(World(shot, apps: apps, front: apps.elements[0]))
        s.engine.start()
        for _ in 0..<600 where s.engine.state != .ready { await pause(0.1) }
        let names = apps.elements.map(\.label) + window.map(\.label).filter { $0.allSatisfy(\.isASCII) }
        var right = [0, 0, 0], spent = [0.0, 0.0, 0.0]
        for p in list {
            let e = English(p.en, surer: p.enScore > p.zhScore + 0.05, score: p.enScore, chinese: p.zhScore)
            for (i, given) in [e.surer ? p.en : p.zh, e.both(p.zh) ?? p.zh, "中文识别：\(p.zh)\n英文识别：\(p.en)"].enumerated() {
                let start = now()
                // Two steps: first one sentence out of both, then what to do.
                let words = i == 2 ? (try? await s.engine.join(given, names: names)) ?? p.zh : given
                let answer = (try? await s.engine.think(scene, words)) ?? "failed"
                spent[i] += now() - start
                let ok = p.want.contains { answer.lowercased().hasPrefix($0.lowercased()) }
                right[i] += ok ? 1 : 0
                print("\(["one ", "both", "join"][i]) \(ok ? "ok  " : "MISS") \(p.zh) | \(p.en) \(i == 2 ? "= \(words) " : "")→ \(answer.replacingOccurrences(of: "\n", with: " / "))")
            }
        }
        print("one \(right[0]) both \(right[1]) join \(right[2]) of \(list.count), \(spent.map { String(format: "%.2f s", $0 / Double(list.count)) })")
        return true
    }
    /// Downloads the model as a new Mac would, into the folder of -modelFolder, and keeps pictures of the card.
    private static func firstStart(_ folder: String, _ s: Session) async -> Bool {
        guard let panel = NSApp.windows.first(where: { $0 is Panel }), let view = panel.contentView else {
            return false
        }
        panel.orderFrontRegardless()
        var last = "", count = 0
        func picture(_ name: String) {
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("card-\(name).png"))
        }
        await pause(0.5)
        s.engine.install()
        let start = now()
        while !Engine.installed, now() - start < 1800 {
            await pause(0.5)
            let line = "\(s.detail) bar \(s.download.map { String(format: "%.3f", $0) } ?? "none")"
            guard line != last else { continue }
            last = line
            print(line)
            count += 1
            if count <= 8 { picture("\(count)") }
            if case .failed = s.engine.state { return false }
        }
        await pause(1)
        print("after: 「\(s.detail)」 \(s.engine.state)")
        picture("done")
        s.engine.start()
        for _ in 0..<300 where s.engine.state != .ready { await pause(0.1) }
        print("model \(s.engine.state)")
        return s.engine.state == .ready
    }
    static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }
}

/// One conversation, from an empty desk to its result.
private struct Story: Decodable {
    struct Step: Decodable { let say: String, expect: Expect, pick: [String: String]? }
    /// What has to be true within ten seconds. `a|b` means either of them. Numbers count from before the step.
    struct Expect: Decodable {
        var app: String?, closed: String?, title: [String]?, shows: [String]?
        /// The status line of the test window, and what the field with the cursor holds.
        var status: String?, text: String?, selected: String?
        var tabs: Int?, windows: Int?
        var moved: String?, pointer: String?, changed: Bool?, still: Bool?, full: Bool?
        /// How far the video is, in percent.
        var at: Double?
        /// It asks which one, or for a 「确定」. It leaves everything as it is. It says that it is done.
        var asks: Bool?, nothing: Bool?, done: Bool?
    }
    let name: String, `in`: String?, needs: String?, steps: [Step]
    /// A window of the site that only guests see. The page is loaded again to get rid of it.
    let guest: String?
}

/// Nothing can be clicked or heard while the main thread is busy, so every test watches that as well.
private final class Pulse: @unchecked Sendable {
    private let lock = NSLock()
    private var worst = 0
    var longest: Int { lock.withLock { worst } }
    init() {
        Task.detached(priority: .high) { [weak self] in
            while let self {
                let start = now()
                await MainActor.run {}
                let ms = Int((now() - start) * 1000)
                self.lock.withLock { self.worst = max(self.worst, ms) }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }
    }
}

@MainActor private final class Trial {
    private let s: Session, aloud: Bool, player: String, pulse = Pulse()
    private var flow: Flow { s.flow }
    /// Names that a story picks from the screen, because nobody knows them before.
    private var names = [String: String](), notes = [String](), times = [Int]()
    init(_ s: Session, aloud: Bool, player: String) {
        self.s = s
        self.aloud = aloud
        self.player = player
    }

    func run(_ path: String) async -> Bool {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
            var stories = try? JSONDecoder().decode([Story].self, from: data)
        else {
            print("cannot read \(path)")
            return false
        }
        if CommandLine.arguments.contains("--lab-only") { stories = stories.filter { $0.in == "lab" } }
        guard AXIsProcessTrusted() else {
            print("needs the accessibility permission")
            return false
        }
        s.engine.note = { [weak self] in self?.notes.append($0) }
        s.engine.start()
        for _ in 0..<600 where s.engine.state == .loading { await Check.pause(0.1) }
        print("model \(s.engine.state)")
        if aloud { guard await microphone(on: true) else { return false } }
        var (right, all) = (0, 0)
        var completed = 0, total = 0
        for story in stories {
            if story.needs == "player", player.isEmpty {
                print("SKIP \(story.name), needs the name of a player")
                continue
            }
            all += story.steps.count
            let score = await tell(story)
            right += score
            total += 1
            if score == story.steps.count, score > 0 { completed += 1 }
        }
        print("stories completed=\(completed)/\(total)")
        if aloud { _ = await microphone(on: false) }
        print(
            "\(right) of \(all) steps, median \(times.sorted().dropFirst(times.count / 2).first ?? 0) ms from the words to the action, main thread busy for \(pulse.longest) ms at most"
        )
        return right == all && all > 0
    }

    // MARK: A story

    /// Returns how many steps went well. A step only makes sense after the one before it, and must not reach an
    /// app that it is not meant for, so a story ends with the first one that fails. The test window can take it.
    private func tell(_ story: Story) async -> Int {
        print("== \(story.name)")
        for name in story.steps.compactMap(\.expect.closed)
        where running.contains(where: { called($0, name) }) {
            print("SKIP \(name) is in use")
            return 0
        }
        let before = Set(running.map(\.processIdentifier))

        names = ["player": player, "name": player.split(separator: "#").first.map(trimmed) ?? ""]
        var stage: NSRunningApplication?
        var folder: URL?
        switch story.in {
        case "lab", "fixture":
            stage = await open(
                Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app"), story.in == "fixture" ? ["--fixture"] : [])
        case "browser": (stage, folder) = await browser()
        default: break
        }
        s.hands.only = stage?.processIdentifier
        var right = 0
        if story.in == nil || stage != nil {
            var front = NSWorkspace.shared.frontmostApplication
            for (i, step) in story.steps.enumerated() {
                guard NSWorkspace.shared.frontmostApplication == front, stage == nil || stage == front else {
                    print("STOP another app came to the front, so somebody is there")
                    break
                }
                if let guest = story.guest, step.expect.moved == nil { await welcome(guest) }
                if await take(step, "\(i + 1)/\(story.steps.count)") {
                    right += 1
                } else if story.in != "lab" {
                    break
                }
                front = NSWorkspace.shared.frontmostApplication
            }
        } else {
            print("FAIL could not start")
        }
        flow.cancel("")
        s.hands.only = nil
        if let stage, !before.contains(stage.processIdentifier) {
            stage.terminate()
            for _ in 0..<30 where !stage.isTerminated { await Check.pause(0.1) }
            guard stage.isTerminated else { return 0 }
        }
        if let folder { try? FileManager.default.removeItem(at: folder) }
        return right
    }
    private func welcome(_ guest: String) async {
        let all = await see().elements
        guard all.contains(where: { has($0.label, guest) }),
            let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return }
        print("  the site asks to sign in, so the page is loaded again")
        for down in [true, false] {
            let r = CGEvent(keyboardEventSource: nil, virtualKey: 15, keyDown: down)
            r?.flags = .maskCommand
            r?.postToPid(app)
        }
        await Check.pause(5)
    }
    private func take(_ step: Story.Step, _ number: String) async -> Bool {
        if let pick = step.pick, await !choose(pick) {
            print("FAIL \(number) 「\(step.say)」 nothing on the screen to pick")
            await dump()
            return false
        }
        let q = filled(step.say)
        notes = []
        let old = await see()
        let (acted, start) = (flow.acted, now())
        let end = aloud ? await speak(q) : await submit(q)
        let trace = await s.hands.desktop.trace
        let ms = Int((flow.acted - end) * 1000)
        let did = flow.acted > acted
        if did { times.append(ms) }
        var missing = "?"
        for _ in 0..<30 {
            missing = await wrong(step.expect, old, did: did) ?? ""
            if missing.isEmpty || now() - start > 25 { break }
            await Check.pause(0.3)
        }
        print(
            "\(missing.isEmpty ? "ok  " : "FAIL") \(number) 「\(q)」 → \(flow.message)\(did ? " (\(ms) ms)" : "")"
        )
        print("  elapsed_ms=\(Int((now() - end) * 1000)) verified=\(flow.message.hasSuffix("✓"))")
        if s.hands.only != nil && missing.isEmpty { for n in notes { print("  \(n)") } }
        if missing.isEmpty { return true }
        if aloud { print("  heard: \(s.versions.prefix(3).joined(separator: " / "))") }
        print("  wanted: \(missing)\n  trace: \(trace)")
        for n in notes { print("  \(n)") }
        dump(old, "before")
        await dump()
        return false
    }
    private func submit(_ q: String) async -> Double {
        // The screen is read before somebody speaks, and speaking takes a while.
        flow.warm()
        await Check.pause(max(1, Double(q.count) * 0.2))
        let end = now()
        flow.submit(q, spoken: true)
        await rest()
        return end
    }
    /// Through the loudspeaker into the microphone, as somebody in the room.
    private func speak(_ q: String) async -> Double {
        let received = flow.received
        await withCheckedContinuation { c in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", "Tingting", q]
            p.terminationHandler = { _ in c.resume() }
            do { try p.run() } catch { c.resume() }
        }
        for _ in 0..<50 where flow.received == received { await Check.pause(0.1) }
        await rest()
        return s.lastVoice
    }
    /// Until everything has settled. One step starts the next, so stop only when nothing new has begun.
    private func rest() async {
        for _ in 0..<60 {
            let job = flow.job
            await job?.value
            await Check.pause(0.02)
            if flow.job == job, ![.planning, .executing, .verifying].contains(flow.phase) { return }
        }
    }
    /// Presses the microphone on the card with the mouse.
    private func microphone(on: Bool) async -> Bool {
        guard let panel = NSApp.windows.first(where: { $0 is Panel }) else { return false }
        panel.orderFrontRegardless()
        await Check.pause(0.5)
        let top = CGDisplayBounds(CGMainDisplayID()).height - panel.frame.maxY
        for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(
                mouseEventSource: nil, mouseType: kind,
                mouseCursorPosition: CGPoint(x: panel.frame.minX + 27, y: top + 27), mouseButton: .left)?
                .post(tap: .cghidEventTap)
            await Check.pause(0.05)
        }
        for _ in 0..<60 where on && !s.mic.running { await Check.pause(0.5) }
        await Check.pause(1)
        print("\(s.listening == on ? "ok  " : "FAIL") the microphone is \(s.listening ? "on" : "off")")
        return s.listening == on
    }

    // MARK: What the screen shows

    private struct Look {
        var world: World?, status = "", text: String?, selected = "", windows = Set<Int>()
        let pointer = CGEvent(source: nil)?.location ?? .zero
        var title: String { world?.snapshot.title ?? "" }
        var elements: [Element] { world?.snapshot.elements ?? [] }
        var tabs: Int {
            let top = (world?.snapshot.bounds.minY ?? 0) + 60
            return elements.filter { $0.kind == .tab && $0.rect.midY < top }.count
        }
        /// Where the things with a name of their own are.
        var places: [String: Double] {
            var out = [String: Double]()
            var twice = Set<String>()
            for e in elements where !e.label.isEmpty {
                if out.updateValue(e.rect.minY, forKey: e.label) != nil { twice.insert(e.label) }
            }
            return out.filter { !twice.contains($0.key) }
        }
        var links: Set<String> {
            Set(elements.filter { $0.kind == .link && $0.label.count > 5 }.map(\.label))
        }
    }
    private var running: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }
    private func windows(_ id: String) -> [AXUIElement] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else {
            return []
        }
        let list = attribute(AXUIElementCreateApplication(app.processIdentifier), "AXWindows")
        return list as? [AXUIElement] ?? []
    }
    private func attribute(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    /// The windows that can be seen. The list of an app also has the tabs behind them and those that are just
    /// closing, and the list of the system has sheets and menus.
    private func shown(_ pid: pid_t, _ app: AXUIElement) -> Set<Int> {
        let frames = (attribute(app, "AXWindows") as? [AXUIElement] ?? []).compactMap { w -> CGRect? in
            guard let p = attribute(w, "AXPosition"), let s = attribute(w, "AXSize") else { return nil }
            var (at, size) = (CGPoint.zero, CGSize.zero)
            AXValueGetValue(p as! AXValue, .cgPoint, &at)
            AXValueGetValue(s as! AXValue, .cgSize, &size)
            return CGRect(origin: at, size: size)
        }
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return Set(
            (all as? [[String: Any]] ?? []).compactMap { w in
                guard w[kCGWindowOwnerPID as String] as? pid_t == pid,
                    let id = w[kCGWindowNumber as String] as? Int,
                    let box = w[kCGWindowBounds as String] as? NSDictionary,
                    let r = CGRect(dictionaryRepresentation: box),
                    frames.contains(where: {
                        abs($0.minX - r.minX) + abs($0.minY - r.minY) < 4
                            && abs($0.width - r.width) + abs($0.height - r.height) < 4
                    })
                else { return nil }
                return id
            })
    }
    private func see() async -> Look {
        var v = Look()
        v.world = try? await s.hands.look(fresh: true, wide: false)
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return v }
        let app = AXUIElementCreateApplication(pid)
        v.windows = shown(pid, app)
        if v.world?.snapshot.secret == false, let focus = attribute(app, "AXFocusedUIElement") {
            v.text = attribute(focus as! AXUIElement, "AXValue") as? String
            v.selected = attribute(focus as! AXUIElement, "AXSelectedText") as? String ?? ""
        }
        let line = v.elements.lazy.flatMap(\.names).first { $0.hasPrefix("status: ") }
        v.status = line.map { String($0.dropFirst(8)) } ?? ""
        return v
    }
    private func has(_ text: String, _ want: String) -> Bool {
        filled(want).lowercased().split(separator: "|").contains { text.lowercased().contains($0) }
    }
    private func called(_ app: NSRunningApplication?, _ want: String) -> Bool {
        let file = app?.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
        return has("\(app?.localizedName ?? "") \(file)", want)
    }
    /// The first thing that is not as expected, together with what is there instead.
    private func wrong(_ e: Story.Expect, _ old: Look, did: Bool) async -> String? {
        let new = await see()
        let front = NSWorkspace.shared.frontmostApplication
        if let only = s.hands.only, front?.processIdentifier != only {
            return "the app of this story in front, is \(front?.localizedName ?? "none")"
        }
        if new.world == nil { return "a window that can be read" }
        if let w = e.app, !called(front, w) { return "app \(w), is \(front?.localizedName ?? "none")" }
        if let w = e.closed, running.contains(where: { called($0, w) }) { return "\(w) closed, still runs" }
        for w in e.title ?? [] where !has(new.title, w) { return "title \(filled(w)), is \(new.title)" }
        if let shows = e.shows {
            let all = new.elements.flatMap(\.names).joined(separator: "\n")
                .replacingOccurrences(
                    of: "[,\u{200E}\u{202A}-\u{202E}]", with: "", options: .regularExpression)
            for w in shows where !has(all, w) { return "\(filled(w)) on the screen" }
        }
        if let w = e.status, new.status != w { return "status \(w), is \(new.status)" }
        if let w = e.text, w.isEmpty ? new.text != "" : new.text?.contains(w) != true {
            return "text 「\(w)」, is 「\(new.text ?? "none")」"
        }
        if let w = e.selected, !new.selected.contains(w) { return "「\(w)」 selected, is 「\(new.selected)」" }
        if let n = e.tabs, new.tabs != old.tabs + n { return "\(n) tabs, from \(old.tabs) to \(new.tabs)" }
        if let n = e.windows {
            let (more, gone) = (new.windows.subtracting(old.windows), old.windows.subtracting(new.windows))
            if n > 0 ? more.count < n : gone.count < -n {
                return "\(n) windows, from \(old.windows.sorted()) to \(new.windows.sorted())"
            }
        }
        if let w = e.moved, let went = way(old, new), went != w { return "moved \(w), went \(went)" }
        if e.pointer == "right", new.pointer.x < old.pointer.x + 20 { return "the pointer further right" }
        if e.changed == true, old.links.subtracting(new.links).count * 3 < old.links.count {
            return
                "other links, \(old.links.intersection(new.links).count) of \(old.links.count) are the same"
        }
        if let w = e.at {
            let spot = new.world.flatMap { Finder($0).playing }.map { $0.at / $0.total * 100 }
            guard let spot else { return "at \(w) %, the time of the video is not on the screen" }
            if abs(spot - w) > 8 { return "at \(w) %, is \(Int(spot)) %" }
        }
        if let w = e.full, new.world?.snapshot.full != w { return "full screen \(w)" }
        if e.still == true, let world = new.world,
            await !TextReader.still(world.snapshot.pid, world.snapshot.bounds)
        {
            return "a picture that stands still"
        }
        if e.asks == true, flow.choices.isEmpty, flow.ticket == nil { return "a question" }
        if e.nothing == true, did || flow.ticket != nil { return "nothing done" }
        if e.done == true, !(did && flow.message.hasSuffix("✓")) { return "done" }
        return nil
    }
    /// Which way the page went. Nil when nothing is left of what was there, which is a whole page.
    private func way(_ old: Look, _ new: Look) -> String? {
        let (a, b) = (old.places, new.places)
        let common = a.compactMap { name, y in b[name].map { $0 - y } }
        let up = common.filter { $0 < -20 }.count
        let down = common.filter { $0 > 20 }.count
        if up + down > 0 { return up > down ? "down" : "up" }
        let (gone, come) = (Set(a.keys).subtracting(b.keys), Set(b.keys).subtracting(a.keys))
        return min(gone.count, come.count) >= 5 ? nil : "nowhere"
    }
    private func dump() async { dump(await see(), "now") }
    private func dump(_ look: Look, _ when: String) {
        guard let w = look.world else { return print("  screen \(when): cannot be read") }
        print(
            "  screen \(when):\n"
                + Core.Scene(w).text.split(separator: "\n").map { "    " + $0 }.joined(separator: "\n"))
    }

    // MARK: Names from the screen

    private func filled(_ text: String) -> String {
        names.reduce(text) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }
    private func trimmed(_ s: Substring) -> String { s.trimmingCharacters(in: .whitespaces) }
    private func choose(_ pick: [String: String]) async -> Bool {
        let links = await see().elements.filter { $0.kind == .link }
        for (kind, name) in pick {
            switch kind {
            case "title":
                // Somebody remembers one part of a title.
                let long = links.filter { $0.rect.width > 100 && $0.label.filter(\.isLetter).count > 10 }
                guard let e = long.dropFirst(long.count / 2).first else { return false }
                let parts = e.label.split { !$0.isLetter && !$0.isNumber }
                guard let part = parts.max(by: { $0.count < $1.count }) else { return false }
                names[name] = String(part.prefix(14))
            case "opponent":
                // The two teams of a game stand next to each other.
                let me = self.names["name"]!.lowercased()
                guard let own = links.first(where: { $0.label.lowercased().hasSuffix(me) }),
                    let e = links.first(where: {
                        abs($0.rect.minY - own.rect.minY) < 90 && abs($0.rect.width - own.rect.width) < 4
                            && (40..<200).contains(abs($0.rect.minX - own.rect.minX))
                            && $0.label.split(separator: " ").count == 2
                    }), let last = e.label.split(separator: " ").last
                else { return false }
                names[name] = String(last)
            default: return false
            }
        }
        return true
    }

    // MARK: Places to start from

    private func open(_ url: URL, _ arguments: [String] = []) async -> NSRunningApplication? {
        let c = NSWorkspace.OpenConfiguration()
        c.arguments = arguments
        c.createsNewApplicationInstance = true
        guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: c) else {
            return nil
        }
        // The first start of an app can take a while to show its window.
        for _ in 0..<150 {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            if front, attribute(AXUIElementCreateApplication(app.processIdentifier), "AXFocusedWindow") != nil
            {
                break
            }
            if !front && !app.isHidden { app.activate() }
            await Check.pause(0.1)
        }
        await Check.pause(1)
        return app
    }
    /// A browser with a profile of its own, which wants Chinese pages.
    private func browser() async -> (NSRunningApplication?, URL?) {
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
        else {
            print("needs Google Chrome")
            return (nil, nil)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sugardive-\(UUID().uuidString)")
        let profile = folder.appendingPathComponent("Default")
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try? #"{"intl":{"selected_languages":"zh-CN,zh","accept_languages":"zh-CN,zh"}}"#.write(
            to: profile.appendingPathComponent("Preferences"), atomically: true, encoding: .utf8)
        let app = await open(
            chrome,
            [
                "--user-data-dir=\(folder.path)", "--no-first-run", "--no-default-browser-check",
                "--use-mock-keychain", "--mute-audio", "about:blank",
            ])
        await Check.pause(2)
        return (app, folder)
    }
}
