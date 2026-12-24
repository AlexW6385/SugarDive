import AVFoundation
import AppKit
import Audio
import Core
import Inference
import Mac
import SwiftUI

/// Connects the microphone and the panel with the flow. Decisions are made in the flow.
@MainActor final class Session: ObservableObject {
    @Published private(set) var listening = false
    /// How loud it is, so that the person can see that the microphone hears them.
    @Published private(set) var level = 0.0
    let hands = Hands()
    let flow: Flow
    let mic = Microphone()
    /// The language model, for everything that is not a plain command.
    let engine = Engine()
    /// All versions of the last transcript, for tests.
    private(set) var versions = [String]()
    /// The question that is open, and how loud the request for it was.
    private var asked = (question: UUID?.none, strength: Float(0))
    /// The last moment somebody spoke, for tests.
    private(set) var lastVoice = 0.0
    /// Something can happen soon, so the clock has to run fast.
    var busy: Bool { listening || flow.phase != .idle }
    @Published private(set) var transcript = ""
    @Published private(set) var listeningNow = false

    var inputLine: String {
        if !flow.heard.isEmpty { return flow.heard }
        if !transcript.isEmpty { return transcript }
        if listeningNow { return "正在听…" }
        return listening ? "请说出你的指令" : "点麦克风开始说话"
    }
    var detail: String {
        if !AXIsProcessTrusted() { return "需要辅助功能权限，点麦克风打开设置" }
        if flow.phase == .planning {
            return flow.message.hasPrefix("第") && flow.message.contains("步 · ") ? flow.message : flow.activity + "…"
        }
        if flow.phase != .idle { return flow.message }
        if !flow.message.isEmpty { return flow.message }
        switch engine.state {
        case .missing: return "还没有装模型，先运行 Scripts/model"
        case .failed(let why): return why
        case .loading: return "正在准备本地模型…"
        case .off, .ready: return ""
        }
    }
    func stopTask() {
        flow.discardSpeech()
        mic.next()
        listeningNow = false
        flow.cancel("已停止当前任务")
    }

    init() {
        flow = Flow(hands)
        flow.mind = engine
        flow.changed = { [weak self] in self?.refresh() }
        flow.diagnostic = { [weak self] in self?.write($0) }
        flow.transcribed = { [weak self] text in
            self?.transcript = text
            self?.write("user " + text)
        }
        flow.recognizing = { [weak self] in self?.mic.recognizing == true }
        flow.phraseEnded = { [weak self] in self?.mic.next() }
        flow.sleep = { [weak self] in self?.sleep() }
        // 15 dB softer than the request.
        flow.faint = { [weak self] in
            guard let self, mic.strength > 0 else { return false }
            return mic.strength < asked.strength * 0.03
        }
        mic.began = { [weak self] in
            self?.listeningNow = true
            self?.flow.warm()
        }
        mic.voice = { [weak self] in
            self?.lastVoice = now()
            self?.flow.voice()
        }
        mic.heard = { [weak self] versions, final in
            guard let self, listening else { return }
            listeningNow = false
            self.versions = versions
            flow.hearing(versions, settled: final)
        }
        mic.failed = { [weak self] why in
            self?.flow.discardSpeech()
            self?.listeningNow = false
            self?.listening = false
            self?.flow.say(why)
        }
        mic.loudness = { [weak self] l in
            guard let self, abs(l - level) > 0.04 else { return }
            level = l
        }
        mic.hint = { [weak self] text in
            self?.listeningNow = false
            guard let flow = self?.flow, flow.heard.isEmpty, flow.phase == .idle else { return }
            if !flow.message.isEmpty && text.hasPrefix("没听清") { return }
            flow.say(text)
        }
        engine.note = { [weak self] in self?.write($0) }
        engine.changed = { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            write("model \(engine.state)")
            // What is on screen now is the first thing that it reads.
            if engine.state == .ready { flow.warm() }
        }
    }
    private func refresh() {
        objectWillChange.send()
        write("flow \(flow.phase) heard「\(flow.heard)」 says「\(flow.message)」")
        if let t = flow.ticket, t.nonce != asked.question { asked = (t.nonce, mic.strength) }
        Marks.show(flow)
    }

    // MARK: Finding problems

    private var log: FileHandle?, written = "", reported = 0.0, ticked = 0.0
    func record(to path: String?) {
        let fm = FileManager.default
        let directory = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SugarDive")
        do {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            if path == nil {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            let file = path.map { URL(fileURLWithPath: $0) }
                ?? directory.appendingPathComponent("session-\(stamp)-\(ProcessInfo.processInfo.processIdentifier).log")
            if !fm.fileExists(atPath: file.path) {
                guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
                else { throw CocoaError(.fileWriteUnknown) }
            }
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            log = handle
            mic.note = { [weak self] in self?.write("mic " + $0) }
            write("start " + stamp)
        } catch { flow.say("会话日志无法创建，请检查磁盘空间和权限") }
    }
    func write(_ line: String) {
        guard let log, line != written else { return }
        written = line
        do { try log.write(contentsOf: Data("\(String(format: "%.2f", now())) \(line)\n".utf8)) }
        catch {
            self.log = nil
            flow.say("会话日志写入失败")
        }
    }

    // MARK: Listening

    func toggle() {
        if listening {
            sleep()
            flow.cancel("")
        } else if AXIsProcessTrusted() {
            listen()
        } else {
            Permission.accessibility()
        }
    }
    func listen() {
        write("listening on")
        transcript = ""
        listening = true
        engine.start()
        mic.start()
        flow.say("")
        flow.warm()
    }
    func sleep() {
        write("listening off")
        flow.discardSpeech()
        listeningNow = false
        listening = false
        level = 0
        mic.stop()
        objectWillChange.send()
    }

    // MARK: Events

    func tick() {
        if listeningNow && !mic.recognizing { listeningNow = false }
        if !listening { engine.rest() }
        if log != nil {
            // Nothing can be heard or clicked while the main thread is busy.
            let late = now() - ticked - (busy ? 0.04 : 0.5)
            if ticked > 0, late > 0.1 { write("busy for \(Int(late * 1000)) ms") }
            ticked = now()
            if listening, now() - reported > 1 {
                reported = now()
                write("mic " + mic.report())
            }
        }
        flow.tick()
    }
    func arrived(_ app: NSRunningApplication) {
        flow.frontChanged()
        Task {
            await hands.arrived(app)
            flow.warm()
        }
    }
}
enum Permission {
    static func accessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
