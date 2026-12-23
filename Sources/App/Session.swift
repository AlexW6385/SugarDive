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
    /// The last transcript, and all versions of it, for checks.
    private(set) var last = "", versions = [String]()
    /// The question that is open, and how loud the request for it was.
    private var asked = (question: UUID?.none, strength: Float(0))
    /// The last moment somebody spoke, for checks.
    private(set) var lastVoice = 0.0
    /// Something can happen soon, so the clock has to run fast.
    var busy: Bool { listening || flow.phase != .idle }
    /// What the panel says.
    var line: String {
        if !flow.heard.isEmpty { return flow.heard }
        if !AXIsProcessTrusted() { return "需要辅助功能权限，点麦克风打开设置" }
        if !flow.message.isEmpty { return flow.message }
        switch engine.state {
        case .missing: return "还没有装模型，先运行 Scripts/model"
        case .failed(let why): return why
        case .loading: return "正在准备…"
        case .off, .ready: return listening ? "在听" : "已暂停"
        }
    }

    init() {
        flow = Flow(hands)
        flow.mind = engine
        flow.changed = { [weak self] in self?.refresh() }
        flow.phraseEnded = { [weak self] in self?.mic.next() }
        flow.sleep = { [weak self] in self?.sleep() }
        // 15 dB softer than the request.
        flow.faint = { [weak self] in
            guard let self, mic.strength > 0 else { return false }
            return mic.strength < asked.strength * 0.03
        }
        mic.began = { [weak self] in self?.flow.warm() }
        mic.voice = { [weak self] in
            self?.lastVoice = now()
            self?.flow.voice()
        }
        mic.heard = { [weak self] versions, final in
            guard let self, listening else { return }
            last = versions[0]
            self.versions = versions
            flow.hearing(versions, settled: final)
        }
        mic.failed = { [weak self] why in
            self?.listening = false
            self?.flow.say(why)
        }
        mic.loudness = { [weak self] l in
            guard let self, abs(l - level) > 0.04 else { return }
            level = l
        }
        mic.hint = { [weak self] text in
            guard let flow = self?.flow, flow.heard.isEmpty, flow.phase == .idle else { return }
            flow.say(text)
        }
        mic.vocabulary = { [weak self] in
            guard let flow = self?.flow else { return [] }
            return Transcript.expected(flow.labels, apps: flow.apps, after: flow.heard)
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
    /// Started with --log and a path. The file then holds everything that was understood, so this is only
    /// for finding a problem together with the person.
    func record(to path: String) {
        FileManager.default.createFile(atPath: path, contents: nil)
        log = FileHandle(forWritingAtPath: path)
        mic.note = { [weak self] in self?.write("mic " + $0) }
        write("start")
    }
    func write(_ line: String) {
        guard let log, line != written else { return }
        written = line
        log.write(Data("\(String(format: "%.2f", now())) \(line)\n".utf8))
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
        listening = true
        engine.start()
        mic.start()
        flow.say("")
        flow.warm()
    }
    func sleep() {
        listening = false
        level = 0
        mic.stop()
        objectWillChange.send()
    }

    /// For checks: plays a recording at its real pace through the same path as the microphone, with a moment
    /// before and after it, and as much noise as a quiet room has. Returns when the last loud moment was.
    func rehearse(_ file: URL, _ gain: Float = 1) async throws -> Double {
        let audio = try AVAudioFile(forReading: file)
        listening = true
        let n = AVAudioFrameCount(audio.processingFormat.sampleRate / 50)
        let start = now()
        var end = 0.0
        for i in 0... {
            guard let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: n) else { break }
            let speaking = i >= 15 && audio.framePosition < audio.length
            if speaking { try audio.read(into: b, frameCount: n) } else { b.frameLength = n }
            for k in 0..<Int(b.frameLength) {
                let voice = speaking ? b.floatChannelData![0][k] * gain : 0
                b.floatChannelData![0][k] = voice + Float.random(in: -0.002...0.002)
            }
            mic.rehearse(b)
            let wait = start + Double(i + 1) * 0.02 - now()
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
            if speaking { end = now() } else if i > 15, end > 0, now() - end > 1.8 { break }
        }
        return lastVoice
    }

    // MARK: Events

    func tick() {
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
