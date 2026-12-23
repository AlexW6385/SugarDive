import AVFoundation
import AppKit
import Audio
import Core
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
    @Published var settings = false
    @Published private(set) var listening = false
    @Published var mode: Listening { didSet { save() } }
    @Published var direct: Bool { didSet { save() } }
    @Published var readsScreen: Bool { didSet { save() } }
    let hands = Hands()
    let flow: Flow
    let mic = Microphone()
    private let keys = AnswerKeys()
    /// The last transcript, for checks.
    private(set) var last = ""
    private var awakeUntil = 0.0, held = false, released = 0.0, lastVoice = 0.0
    /// Something can happen soon, so the clock has to run fast.
    var busy: Bool { listening || held || released > 0 || flow.phase != .idle }

    init() {
        let d = UserDefaults.standard
        mode = Listening(rawValue: d.string(forKey: "listening") ?? "") ?? .always
        direct = d.bool(forKey: "direct")
        readsScreen = d.object(forKey: "readsScreen") as? Bool ?? true
        flow = Flow(hands)
        flow.changed = { [weak self] in self?.refresh() }
        flow.phraseEnded = { [weak self] in self?.mic.next() }
        flow.sleep = { [weak self] in self?.sleep() }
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
        keys.confirm = { [weak self] in self?.submit() }
        keys.cancel = { [weak self] in self?.flow.cancel() }
        mic.vocabulary = { [weak self] in Transcript.expected(self?.flow.labels ?? []) }
        apply()
    }
    private func save() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "listening")
        d.set(direct, forKey: "direct")
        d.set(readsScreen, forKey: "readsScreen")
        apply()
    }
    private func apply() {
        flow.direct = direct
        hands.readsScreen = readsScreen
    }
    private func refresh() {
        objectWillChange.send()
        Marks.show(flow)
        keys.active = flow.phase == .preview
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
        mic.start()
        flow.say(mode == .wake ? "叫一声「小糖」再说指令" : "在听，直接说")
        flow.warm()
    }
    func sleep() {
        listening = false
        held = false
        mic.stop()
        objectWillChange.send()
    }
    private func heard(_ versions: [String], _ final: Bool) {
        guard listening else { return }
        last = versions[0]
        var clean = versions
        for (i, v) in versions.enumerated() {
            guard let r = ["小糖", "小唐", "小汤"].lazy.compactMap({ v.range(of: $0) }).first else { continue }
            clean[i] = String(v[r.upperBound...])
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
            mic.start()
            flow.say("在听，松开就执行")
            flow.warm()
        } else if held {
            held = false
            released = now()
            mic.finish()
        }
    }

    /// For checks: plays a recording at its real pace through the same path as the microphone. Returns
    /// when the last loud moment was.
    func rehearse(_ file: URL) async throws -> Double {
        let audio = try AVAudioFile(forReading: file)
        listening = true
        awakeUntil = 0
        let n = AVAudioFrameCount(audio.processingFormat.sampleRate / 50)
        let start = now()
        var i = 0
        func push(_ b: AVAudioPCMBuffer) async {
            mic.rehearse(b)
            i += 1
            let wait = start + Double(i) * 0.02 - now()
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
        }
        while audio.framePosition < audio.length {
            guard let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: n) else { break }
            try audio.read(into: b, frameCount: n)
            await push(b)
        }
        let end = lastVoice
        for _ in 0..<90 {
            guard let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: n) else { break }
            b.frameLength = n
            for k in 0..<Int(n) { b.floatChannelData![0][k] = Float.random(in: -0.0008...0.0008) }
            await push(b)
        }
        return end
    }

    // MARK: Events

    func tick() {
        if released > 0, now() - released > 0.35 {
            // The final transcript did not come in time. The last partial one is good enough.
            released = 0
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
