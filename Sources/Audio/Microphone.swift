import AVFoundation
import Core

/// Listens until told to stop. While it is quiet only the loudness is measured. Speech opens a part of a phrase,
/// which also gets the half second before it, so the first syllable is not lost. A short pause closes the part,
/// because only then the last words are written at once. If the person goes on, the next part is added to the
/// same phrase.
public final class Microphone {
    /// Somebody started to speak.
    public var began: () -> Void = {}
    /// The current phrase so far, and whether only new words can still change it.
    public var heard: (String, Bool) -> Void = { _, _ in }
    /// Sound above the background level.
    public var voice: () -> Void = {}
    public var failed: (String) -> Void = { _ in }
    /// How loud it is, from 0 to 1, a dozen times a second.
    public var loudness: (Double) -> Void = { _ in }
    /// Something the person should know while listening goes on.
    public var hint: (String) -> Void = { _ in }
    /// What happens in here, step by step. Only set to find a problem.
    public var note: ((String) -> Void)? { didSet { gate.tracing = note != nil } }
    /// The loudest moment of the words that were heard last. Zero when unknown.
    public private(set) var strength: Float = 0
    /// Names of apps and controls that may be said, see `Transcript.hints`. They are not stored.
    public var hints: () -> String = { "" }
    /// The same names as they are written.
    public var names: () -> [String] = { [] }
    public private(set) var active = false
    /// Sound is coming in. Right after `start` it can still be missing permissions or a language pack.
    public var recognizing: Bool { parts.values.contains { !$0.done } }
    public var running: Bool { line != nil }
    public var arriving: Bool { running && gate.sofar.pieces > 0 }

    /// A new one every time, because an old one may still hold on to a device that is gone.
    private struct Line: @unchecked Sendable {
        let engine: AVAudioEngine, sink: AVAudioSinkNode, format: AVAudioFormat
    }
    private var line: Line?
    /// Opening a device can take seconds, and nothing can be clicked while the main thread waits for it.
    private let opener = DispatchQueue(label: "SugarDive.device", qos: .userInitiated)
    private let gate = VoiceGate(), queue = DispatchQueue(label: "SugarDive.sound", qos: .userInteractive)
    private let speech: Speech
    private struct Part { let sound: Speech.Part, text: String, done: Bool }
    /// Of the current phrase, in the order they were spoken, and how loud each one was.
    private var parts = [Int: Part](), serial = 0, tops = [Int: Float]()
    private var observer: NSObjectProtocol?
    private var started = 0, opened = 0, retried = false

    /// `folder` is where the recognizer and its model are.
    public init(_ folder: URL) { speech = Speech(folder) }
    public static var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    public static func request() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
    public func start() {
        guard !active else { return }
        active = true
        retried = false
        started += 1
        let turn = started
        Task { @MainActor in
            let allowed = await Microphone.request()
            // Turned off again, and maybe on, while the system was asking.
            guard active, turn == started else { return }
            guard allowed else { return fail("Allow microphone access to continue") }
            // Nobody has to wait for the model, because what is said meanwhile is kept.
            let begun = now()
            speech.load { [weak self] why in
                self?.note?("recognizer \(why ?? "ready") after \(Int((now() - begun) * 1000)) ms")
                if why != nil { self?.fail("Speech recognition failed to start. Reopen SugarDive.") }
            }
            open()
        }
    }
    /// Gives the memory of the recognizer back.
    public func rest() { if !active { speech.unload() } }
    private func fail(_ why: String) {
        stop()
        failed(why)
    }
    private func open() {
        close()
        opened += 1
        let turn = opened
        opener.async {
            let result = Result { try self.capture() }
            DispatchQueue.main.async {
                guard self.active, self.opened == turn else {
                    if case .success(let line) = result { self.release(line) }
                    return
                }
                switch result {
                case .success(let line): self.use(line)
                case .failure(let error):
                    self.fail(error is Missing ? "No microphone available" : "Can’t open microphone. Another app may be using it.")
                }
            }
        }
    }
    private func use(_ line: Line) {
        self.line = line
        let engine = line.engine
        let format = line.format
        let turn = opened
        note?("open \(Int(format.sampleRate)) Hz, \(format.channelCount) ch")
        // Plugging in headphones stops the engine. Pick up the new device and go on.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) {
            [weak self] _ in
            guard let self, self.active, self.opened == turn else { return }
            // Some devices also announce a change when they start, although nothing is different.
            let new = engine.inputNode.outputFormat(forBus: 0)
            let same = new.sampleRate == format.sampleRate && new.channelCount == format.channelCount
            self.note?("configuration changed, running \(engine.isRunning), same \(same)")
            if engine.isRunning, same { return }
            self.again(turn)
        }
        // It may have changed while it was opened.
        if !engine.isRunning {
            guard !retried else { return fail("Can’t open microphone. Another app may be using it.") }
            retried = true
            return again(turn)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if self.active, self.opened == turn { self.listenToSilence() }
        }
    }
    private func again(_ turn: Int) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if self.active, self.opened == turn { self.open() }
        }
    }
    /// A microphone that is there but sends nothing looks just like one that hears nobody.
    private func listenToSilence() {
        let name = AVCaptureDevice.default(for: .audio)?.localizedName ?? ""
        let (pieces, peak) = gate.sofar
        if pieces == 0 {
            guard retried else {
                note?("no sound arrives, opening again")
                retried = true
                close()
                return open()
            }
            fail("No response from \(name). Try another input.")
        } else if peak == 0 {
            hint("No sound from \(name). Check for mute.")
        }
    }
    private struct Missing: Error {}
    private func capture() throws -> Line {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)
        else { throw Missing() }
        _ = gate.close()
        gate.reset()
        // A tap hands over sound in pieces of 100 ms, which is too coarse to notice a pause quickly. A sink
        // gets it as the hardware does, about every 10 ms. It runs on the audio thread, so it only copies.
        let sink = AVAudioSinkNode { [weak self, queue] _, count, list in
            guard let b = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: count),
                let to = b.floatChannelData?[0]
            else { return noErr }
            b.frameLength = count
            for i in 0..<Int(count) { to[i] = 0 }
            let channels = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            for c in channels {
                guard let from = c.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(count) { to[i] += from[i] / Float(channels.count) }
            }
            queue.async { self?.take(b) }
            return noErr
        }
        engine.attach(sink)
        engine.connect(input, to: sink, format: format)
        engine.prepare()
        try engine.start()
        return Line(engine: engine, sink: sink, format: format)
    }
    /// How often the microphone was opened, and what arrived since the last question.
    public func report() -> String {
        let count = gate.takeCount()
        return "opened \(opened) times, \(count), floor \(gate.background) \(gate.trace())"
    }
    private func take(_ buffer: AVAudioPCMBuffer) {
        let event = gate.take(buffer)
        if gate.sofar.pieces == 1 { DispatchQueue.main.async { self.note?("first sound") } }
        if let power = gate.reading() {
            // From a whisper to a loud voice.
            let level = Double(min(1, max(0, (10 * log10(max(power, 1e-9)) + 60) / 40)))
            DispatchQueue.main.async { self.loudness(self.active ? level : 0) }
        }
        switch event {
        case nil: break
        case .loud: DispatchQueue.main.async { self.voice() }
        case .onset:
            DispatchQueue.main.async {
                self.note?("speech starts")
                self.begin()
                self.voice()
            }
        case .pause:
            DispatchQueue.main.async {
                self.note?("pause")
                self.finish()
            }
        }
    }
    private var flushing = false
    public func finalizeSegment() {
        guard recognizing, !flushing else { return }
        flushing = true
        finish()
    }
    private func begin() {
        guard active, !flushing else { return }
        serial += 1
        let id = serial
        let sound = speech.listen(hints()) { [weak self] text, over in self?.update(id, text, over) }
        parts[id] = Part(sound: sound, text: "", done: false)
        gate.open(sound)
        began()
    }
    private func update(_ id: Int, _ raw: String, _ done: Bool) {
        note?("part \(id) final \(done) \(raw)")
        guard active, let part = parts[id] else { return }
        let text = Transcript.tidy(raw, names: names())
        parts[id] = done && Reply.noise(text) ? nil : Part(sound: part.sound, text: text, done: done)
        let list = parts.sorted { $0.key < $1.key }.map(\.value)
        let whole = Transcript.join(list.map(\.text).filter { !$0.isEmpty }.map { [$0] }).first
        let final = list.allSatisfy(\.done)
        if final && flushing {
            flushing = false
            // Release any onset queued while waiting for the final transcript.
            _ = gate.close()
        }
        if let whole { heard(whole, final) }
        else if final { heard("", true) }
        if whole == nil, done, gate.voiced { hint("Couldn’t make out the words. Try again.") }
    }
    /// The phrase is over. Whatever is said from now on belongs to the next one.
    public func next() {
        flushing = false
        finish()
        strength = parts.filter { !$0.value.text.isEmpty }.compactMap { tops[$0.key] }.max() ?? 0
        tops = [:]
        let old = parts
        parts = [:]
        for p in old.values where !p.done { p.sound.cancel() }
    }
    /// Asks for the final transcript of what was said so far.
    private func finish() {
        let (sound, top) = gate.close()
        guard let sound else { return }
        tops[serial] = top
        (sound as? Speech.Part)?.end()
    }
    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let line { release(line) }
        line = nil
    }
    private func release(_ line: Line) {
        opener.async {
            line.engine.stop()
            line.engine.disconnectNodeInput(line.sink)
            line.engine.detach(line.sink)
        }
    }
    public func stop() {
        active = false
        next()
        close()
    }
}

/// Takes the sound of somebody who speaks.
protocol Hearer: AnyObject, Sendable { func append(_ b: AVAudioPCMBuffer) }

/// Decides whether somebody speaks, and keeps the last moments of sound.
final class VoiceGate: @unchecked Sendable {
    enum Event { case loud, onset, pause }
    /// What arrived so far, for checks.
    struct Count { var buffers = 0, steps = 0, loud = 0, power: Float = 0 }
    private var count = Count()
    func takeCount() -> Count {
        lock.withLock {
            defer { count = Count() }
            return count
        }
    }
    var background: Float { lock.withLock { floor } }
    /// The part that ended last was loud for long enough and without gaps, as speech is. Typing is not.
    var voiced: Bool { lock.withLock { total >= 15 && total * 5 >= (length - silence) * 3 } }
    /// Pieces of sound since the microphone was opened, and the loudest moment.
    var sofar: (pieces: Int, peak: Float) { lock.withLock { (pieces, peak) } }
    private var pieces = 0, peak: Float = 0
    /// A different input device may send fewer samples per step. A partial step from
    /// the previous rate could otherwise leave the equality check in take unreachable.
    func reset() {
        lock.withLock {
            clear()
            (pieces, peak, sum, samples) = (0, 0, 0, 0)
            (silence, spoke, total, length, top) = (0, 0, 0, 0, 0)
            floor = 1e-5
            latest = nil
            count = Count()
            steps = []
        }
    }
    private let lock = NSLock()
    private var part: Hearer?
    private var recent = [AVAudioPCMBuffer](), waiting = false, floor: Float = 1e-5
    /// Loudness is judged in steps of 20 ms, however long the buffers are. These count steps.
    private var silence = 0, spoke = 0, total = 0, length = 0
    /// Before somebody speaks: how clearly, for how many steps, and which of the last ones were loud.
    private var evidence: Float = 0, run = 0, window: UInt32 = 0
    /// The loudest step of this part.
    private var top: Float = 0
    private var latest: Float?
    private var sum: Float = 0, samples = 0
    /// To find a problem: the loudness of every step from 0 (-70 dB) to 9, as a letter where it was taken for
    /// speech.
    private var tracingEnabled = false
    var tracing: Bool {
        get { lock.withLock { tracingEnabled } }
        set { lock.withLock { tracingEnabled = newValue } }
    }
    private var steps = [UInt8]()
    func trace() -> String {
        lock.withLock {
            defer { steps = [] }
            return String(decoding: steps, as: UTF8.self)
        }
    }

    func open(_ new: Hearer) {
        lock.withLock {
            for b in recent { new.append(b) }
            recent = []
            part = new
            waiting = false
            (silence, spoke, total, length, top) = (0, 0, 0, 0, 0)
        }
    }
    /// The loudness of the last step, for every fourth one.
    func reading() -> Float? {
        lock.withLock {
            defer { latest = nil }
            return latest
        }
    }
    /// The part that was open, and the loudest moment in it.
    func close() -> (Hearer?, Float) {
        lock.withLock {
            defer { clear() }
            return (part, top)
        }
    }
    private func clear() {
        part = nil
        recent = []
        waiting = false
        (evidence, run, window) = (0, 0, 0)
    }
    func take(_ buffer: AVAudioPCMBuffer) -> Event? {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        let step = max(1, Int(buffer.format.sampleRate / 50))
        return lock.withLock {
            if let part {
                part.append(buffer)
            } else {
                keep(buffer)
            }
            count.buffers += 1
            pieces += 1
            var out: Event?
            for i in 0..<Int(buffer.frameLength) {
                sum += data[i] * data[i]
                samples += 1
                guard samples >= step else { continue }
                let power = sum / Float(samples)
                let bar = bar(power)
                peak = max(peak, power)
                count.steps += 1
                count.loud += power > bar ? 1 : 0
                count.power = max(count.power, power)
                if count.steps % 4 == 0 { latest = power }
                if tracingEnabled {
                    let level = power > 1e-9 ? max(0, min(9, Int((10 * log10(power) + 70) / 5))) : 0
                    steps.append(UInt8(level) + (power > bar ? 97 : 48))
                }
                (sum, samples) = (0, 0)
                if let e = hear(power, bar), e != .loud || out == nil { out = e }
            }
            return out
        }
    }
    private func hear(_ power: Float, _ bar: Float) -> Event? {
        guard part != nil else {
            guard begins(power, bar), !waiting else { return nil }
            waiting = true
            return .onset
        }
        length += 1
        top = max(top, power)
        // 25 dB below the voice is the room or the end of an echo, even where that is not quiet.
        if power > max(bar, top * 0.003) {
            (silence, spoke, total) = (0, spoke + 1, total + 1)
            return .loud
        }
        silence += 1
        // Short pauses within a sentence stay in the same part.
        guard silence >= 21, spoke >= 3 else { return nil }
        spoke = 0
        return .pause
    }
    /// A tenth of a second of clear sound, or soft sound during most of half a second. A key or the mouse is
    /// over before that. Nothing is lost by waiting, because the sound before is kept.
    private func begins(_ power: Float, _ bar: Float) -> Bool {
        let loud = power > bar
        window = (window << 1 | (loud ? 1 : 0)) & 0x1FF_FFFF
        if loud {
            evidence += min(15, 10 * log10(power / bar))
            run += 1
        } else {
            evidence = max(0, evidence - 6)
            if evidence == 0 { run = 0 }
        }
        return (evidence >= 60 && run >= 5) || window.nonzeroBitCount >= 14
    }
    /// The first syllable is over before anybody knows that it was one, so most of a second is kept.
    private func keep(_ buffer: AVAudioPCMBuffer) {
        recent.append(buffer)
        let limit = Int(0.8 * buffer.format.sampleRate / Double(buffer.frameLength)) + 1
        // Once a part is on its way nothing may be dropped any more.
        if !waiting, recent.count > limit { recent.removeFirst(recent.count - limit) }
    }
    /// What counts as loud: a background level that follows quiet sound quickly and loud sound slowly, and
    /// some distance. A soft voice in front of a laptop can be as low as 0.002, so in a quiet room little is
    /// enough. In a loud one people raise their voice, but not by as much.
    func bar(_ power: Float) -> Float {
        // Some devices send exact zeros while nobody speaks, from which nothing could grow.
        floor = power < floor ? max(floor * 0.8 + power * 0.2, 1e-7) : min(floor * 1.004, 1e-3)
        return min(max(floor * 6, 2e-6), max(4e-4, floor * 2.5))
    }
}
