import AVFoundation
import AppKit
import Audio
import Core
import Mac
import Speech

// Diagnostics are launched explicitly from the installed bundle. Do not report window
// names, user-entered text, captured images, audio or transcripts.
@MainActor enum Diagnostics {
    static var stage = "start"
    static func status() {
        print(
            "accessibility=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess()) input=\(CGPreflightListenEventAccess()) microphone=\(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized) speech=\(SFSpeechRecognizer.authorizationStatus() == .authorized)"
        )
        fflush(stdout)
    }
    static func run(_ command: String, session: Session) async {
        status()
        switch command {
        case "--request-audio":
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            print("microphone request=\(allowed)")
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { value in
                    continuation.resume(returning: value == .authorized)
                }
            }
            print("speech request=\(speech)")
        case "--request-ax":
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case "--request-screen": _ = CGRequestScreenCaptureAccess()
        case "--request-input": _ = CGRequestListenEventAccess()
        case "--audio-check":
            await audioCheck()
        case "--capture", "--capture-quick":
            guard CGPreflightScreenCaptureAccess() else {
                print("screen denied")
                exit(1)
            }
            let w = NSWindow(
                contentRect: NSRect(x: 20, y: 50, width: 700, height: 370), styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            w.title = "SugarDive · 仅测此合成窗口（关闭即停止）"
            w.isReleasedWhenClosed = false
            w.orderFrontRegardless()
            do { try await captureTrial(w, seconds: command == "--capture" ? 60 : 3) } catch {
                print("capture failed", (error as NSError).code)
                exit(1)
            }
        case "--lab-ax", "--lab-vision", "--lab-drag", "--lab-click", "--lab-scroll":
            do { try await live(session, command: command) } catch {
                print(
                    "lab failed at", stage,
                    (error as? Problem).map { String(describing: $0) } ?? String((error as NSError).code),
                    "trace:", await session.desktop.trace)
                exit(1)
            }
        case "--app-check":
            do { try await AppCheck.run(session) } catch {
                print("app failed at", stage, (error as? Problem).map { String(describing: $0) } ?? "error")
                exit(1)
            }
        default: break
        }
        status()
        exit(0)
    }
    static func audioCheck() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            if format.sampleRate > 0 && format.channelCount > 0 {
                let count = Counter()
                node.installTap(onBus: 0, bufferSize: 960, format: format) { buffer, _ in
                    count.add(Int(buffer.frameLength))
                }
                do {
                    try engine.start()
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch { print("mic start failed") }
                engine.stop()
                node.removeTap(onBus: 0)
                print("mic rate=\(format.sampleRate) frames=\(count.value)")
            }
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
            let r = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), r.supportsOnDeviceRecognition,
            r.isAvailable
        else {
            print("on-device speech blocked")
            return
        }
        // Fixed synthetic sentences from Scripts/speech-bench, so their transcripts are safe to print.
        let texts = [
            "点右边的收藏", "点左边的收藏", "下翻半页", "停止", "第二个", "点右边不左边的", "打开算了", "选择star", "移到右上角", "不要删除",
        ]
        func recognize(_ i: Int, _ vocabulary: [String], limit: Double) async -> (String?, Int) {
            let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(
                ".build/samples/\(i+1).wav")
            guard FileManager.default.fileExists(atPath: url.path) else { return (nil, 0) }
            let req = SFSpeechURLRecognitionRequest(url: url)
            req.requiresOnDeviceRecognition = true
            req.shouldReportPartialResults = false
            req.contextualStrings = vocabulary
            let done = Counter()
            let heard = Heard()
            let start = now()
            let task = r.recognitionTask(with: req) { response, error in
                if let response, response.isFinal {
                    heard.text = response.bestTranscription.formattedString
                    done.add(1)
                } else if error != nil {
                    done.add(1)
                }
            }
            while done.value == 0 && now() - start < limit {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            task.cancel()
            return (heard.text, Int((now() - start) * 1000))
        }
        // The first request after a launch loads the model. Time it apart from the rest.
        let warm = await recognize(3, [], limit: 60)
        print("speech warmup ok=\(warm.0 != nil) ms=\(warm.1)")
        for (name, vocabulary) in [("plain", []), ("vocabulary", Microphone.vocabulary)] {
            var correct = 0
            for (i, gold) in texts.enumerated() {
                let (text, ms) = await recognize(i, vocabulary, limit: 8)
                let ok =
                    text.map(Spoken.normalize)?.lowercased().filter { $0.isLetter || $0.isNumber } == gold
                if ok { correct += 1 }
                print("speech \(name) case=\(i+1) ok=\(ok) ms=\(ms) heard=\(text ?? "nothing")")
                fflush(stdout)
            }
            print("speech \(name) correct=\(correct)/\(texts.count)")
        }
    }
    static func live(_ session: Session, command: String) async throws {
        let vision = command == "--lab-vision"
        let drag = command == "--lab-drag"
        let click = command == "--lab-click"
        let scroll = command == "--lab-scroll"
        guard AXIsProcessTrusted(), !vision || CGPreflightScreenCaptureAccess() else { throw Problem.denied }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = [scroll ? "30" : "10", "42", drag ? "--drag" : vision ? "--canvas" : "--ax"]
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Lab.app")
        stage = "launch"
        let lab = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard lab.bundleURL?.standardizedFileURL == url.standardizedFileURL else { throw Problem.denied }
        defer { lab.terminate() }
        guard lab.bundleIdentifier == "io.github.AlexW6385.SugarDive.Lab" else { throw Problem.denied }
        let pid = lab.processIdentifier
        stage = "wait for front"
        for _ in 0..<50 where NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await Task.sleep(nanoseconds: 700_000_000)
        let desktop = session.desktop
        for trial in 0..<(vision ? 3 : drag || scroll ? 1 : 2) {
            let start = now()
            stage = "observe \(trial)"
            guard !lab.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                throw Problem.stale
            }
            var s = try await desktop.observe(limit: 900, onlyPID: pid)
            guard s.pid == pid else { throw Problem.stale }
            print("observe trial=\(trial) count=\(s.elements.count) partial=\(s.partial)")
            if vision {
                stage = "allow pixels \(trial)"
                guard await desktop.allowPixels(s) else { throw Problem.denied }
                stage = "ocr \(trial)"
                let items = try await session.pixels.read(s, mode: ["P2", "P3", "P4"][trial])
                print("ocr count=\(items.count) matching=\(items.filter{$0.label.contains("收藏")}.count)")
                stage = "observe after ocr \(trial)"
                let fresh = try await desktop.observe(limit: 900, onlyPID: pid)
                guard fresh.same(s), await desktop.allowPixels(fresh) else { throw Problem.stale }
                stage = "bind \(trial)"
                s = try await desktop.bind(fresh, items)
                // The capture can include a window lying on top. Only what was bound belongs to the Lab.
                print("bound count=\(s.elements.count) \(s.elements.map { "\($0.label) \($0.rect.integral)" })")
            }
            if drag { s = try await desktop.dropTargets(s) }
            stage = "resolve \(trial)"
            let goal = drag ? "把项目拖到目标文件夹" : scroll ? "下翻半页" : trial % 2 == 0 ? "点右边的收藏" : "点左边的收藏"
            var a = Local.decide(goal, s)
            if click && a.op == .press { a.op = .click }
            print(
                "trial=\(trial) targets=\(s.elements.count) ms=\((now()-start)*1000) proposal=\(a.op.rawValue)"
            )
            guard let e = s.get(a.target) else { throw Problem.invalid }
            if drag {
                guard a.op == .drag, e.label == "项目", s.get(a.to)?.label == "目标文件夹",
                    s.dropBounds[a.to!] != nil
                else { throw Problem.denied }
            } else if scroll {
                guard a.op == .scroll, e.role == "AXScrollArea" else { throw Problem.denied }
            } else {
                guard e.label == "收藏", (e.center.x > s.bounds.midX) == (trial % 2 == 0) else {
                    throw Problem.invalid
                }
                if vision { continue }
                guard e.role == "AXCheckBox", a.op == (click ? .click : .press) else { throw Problem.denied }
            }
            guard !lab.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                throw Problem.stale
            }
            stage = "review \(trial)"
            session.invalidate(.planning)
            let t = try session.gate.offer(a, s, session.gate.epoch)
            session.draw([e], numbered: false)
            try await Task.sleep(nanoseconds: 300_000_000)
            session.clearOverlay()
            let fresh = try await desktop.review(t)
            try session.gate.claim(t, fresh, confirmed: true)
            guard !lab.isTerminated, t.snapshot.pid == pid else { throw Problem.stale }
            stage = "execute \(trial)"
            let submitted = now()
            try await desktop.execute(t, session.interlock)
            session.gate.sent()
            try await Task.sleep(nanoseconds: 250_000_000)
            stage = "verify \(trial)"
            let verified = try await desktop.verify(t)
            session.gate.finish(a.op, verified: verified)
            guard verified else { throw Problem.unavailable }
            print("verified=true submitMS=\((submitted-start)*1000) verifyMS=\((now()-start)*1000)")
        }
        await session.pixels.stop()
        print("lab passed")
    }
}
private final class Heard: @unchecked Sendable {
    private var value: String?
    private let lock = NSLock()
    var text: String? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
private final class Counter: @unchecked Sendable {
    private var n = 0
    private let lock = NSLock()
    var value: Int { lock.withLock { n } }
    func add(_ x: Int) { lock.withLock { n += x } }
}
