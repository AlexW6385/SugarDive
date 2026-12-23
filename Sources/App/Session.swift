import AVFoundation
import AppKit
import Audio
import Core
import Inference
import Mac
import SwiftUI

/// Connects the microphone, the keyboard and the panel with the flow. Decisions are made in the flow.
@MainActor final class Session: ObservableObject {
    enum Listening: String, CaseIterable {
        case always, hold, wake
        var name: String {
            switch self {
            case .always: return "一直听"
            case .hold: return "按住右 ⌥ 说话"
            case .wake: return "先叫「小糖」"
            }
        }
    }
    @Published var typed = ""
    /// Raised to put the cursor into the text field.
    @Published var wantsText = 0
    @Published var settings = false
    @Published private(set) var listening = false
    /// How loud it is, so that the person can see that the microphone hears them.
    @Published private(set) var level = 0.0
    @Published var mode: Listening { didSet { save() } }
    @Published var direct: Bool { didSet { save() } }
    @Published var readsScreen: Bool { didSet { save() } }
    /// Off in checks, which must not change what the person has chosen.
    var saves = true
    let hands = Hands()
    let flow: Flow
    let mic = Microphone()
    /// The language model, for everything that is not a plain command.
    let engine = Engine()
    private let keys = AnswerKeys()
    /// The last transcript, and all versions of it, for checks.
    private(set) var last = "", versions = [String]()
    private var awakeUntil = 0.0, held = false, released = 0.0
    /// The question that is open, and how loud the request for it was.
    private var asked = (question: UUID?.none, strength: Float(0))
    /// The last moment somebody spoke, for checks.
    private(set) var lastVoice = 0.0
    /// Something can happen soon, so the clock has to run fast.
    var busy: Bool { listening || held || released > 0 || flow.phase != .idle }

    init() {
        let d = UserDefaults.standard
        mode = Listening(rawValue: d.string(forKey: "listening") ?? "") ?? .always
        direct = d.object(forKey: "direct") as? Bool ?? true
        readsScreen = d.object(forKey: "readsScreen") as? Bool ?? true
        flow = Flow(hands)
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
        mic.heard = { [weak self] versions, final in self?.heard(versions, final) }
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
        flow.mind = engine
        engine.note = { [weak self] in self?.write($0) }
        engine.changed = { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            write("model \(engine.state)")
            // What is on screen now is the first thing that it reads.
            if engine.state == .ready { flow.warm() }
        }
        keys.confirm = { [weak self] in self?.submit() }
        keys.cancel = { [weak self] in self?.flow.cancel() }
        mic.vocabulary = { [weak self] in
            guard let flow = self?.flow else { return [] }
            return Transcript.expected(flow.labels, apps: flow.apps, after: flow.heard)
        }
        apply()
    }
    private func save() {
        apply()
        guard saves else { return }
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "listening")
        d.set(direct, forKey: "direct")
        d.set(readsScreen, forKey: "readsScreen")
    }
    private func apply() {
        flow.direct = direct
        hands.readsScreen = readsScreen
    }
    private func refresh() {
        objectWillChange.send()
        write("flow \(flow.phase) heard「\(flow.heard)」 says「\(flow.message)」")
        if let t = flow.ticket, t.nonce != asked.question { asked = (t.nonce, mic.strength) }
        Marks.show(flow)
        keys.active = flow.phase == .preview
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
        guard listening else { return listen() }
        sleep()
        flow.cancel("没在听，点麦克风开始")
    }
    func listen() {
        listening = true
        awakeUntil = 0
        mic.eager = false
        engine.start()
        mic.start()
        flow.say(mode == .wake ? "叫一声「小糖」再说指令" : "在听，直接说")
        flow.warm()
    }
    func sleep() {
        listening = false
        held = false
        level = 0
        mic.stop()
        objectWillChange.send()
    }
    private func heard(_ versions: [String], _ final: Bool) {
        guard listening else { return }
        last = versions[0]
        self.versions = versions
        // `tick` says that nothing was heard.
        if released > 0, final, Reply.noise(last) { return }
        var clean = versions
        for (i, v) in versions.enumerated() {
            guard let rest = Transcript.after("小糖", in: v) else { continue }
            clean[i] = rest
            awakeUntil = now() + 20
        }
        guard mode != .wake || held || now() < awakeUntil else { return }
        if clean.first?.isEmpty != false {
            flow.say("我在，请说")
            return
        }
        // Following requests do not need the name again for a while.
        awakeUntil = max(awakeUntil, now() + 20)
        if final, released > 0 {
            released = 0
            flow.finish(clean)
            if mode == .hold { sleep() }
        } else {
            flow.hearing(clean, settled: final)
        }
    }
    /// Holding a key is the fastest way to talk: letting go says exactly when the phrase is over.
    func hold(_ down: Bool) {
        guard mode == .hold || held else { return }
        if down {
            guard !held else { return }
            held = true
            listening = true
            mic.eager = true
            engine.start()
            mic.start()
            // An open question stays on the panel, since the next words are probably the answer.
            if flow.phase == .idle { flow.say("在听，松开就执行") }
            flow.warm()
        } else if held {
            held = false
            released = now()
            mic.finish()
        }
    }

    /// For checks: plays a recording at its real pace through the same path as the microphone, with a moment
    /// before and after it, and as much noise as a quiet room has. Returns when the last loud moment was.
    func rehearse(_ file: URL, _ gain: Float = 1) async throws -> Double {
        let audio = try AVAudioFile(forReading: file)
        listening = true
        awakeUntil = 0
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
        }
        if log != nil, listening, now() - reported > 1 {
            reported = now()
            write("mic " + mic.report())
        }
        if released > 0, now() - released > 0.35 {
            // The final transcript did not come in time. The last partial one is good enough.
            released = 0
            if flow.heard.isEmpty, flow.phase == .idle { flow.say("没听到，按住右 ⌥ 再说一次") }
            flow.finish()
            if mode == .hold { sleep() }
        } else if released == 0, !held {
            flow.tick()
        }
    }
    func submit() {
        let text = typed
        typed = ""
        // Return on an empty field confirms what is on offer. Pressed right when the question appears, it
        // was meant for something else.
        if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            flow.submit(text)
        } else if flow.age > 0.4 {
            flow.confirm()
        }
    }
    func arrived(_ app: NSRunningApplication) {
        flow.frontChanged()
        Task {
            await hands.arrived(app)
            flow.warm()
        }
    }
}
