import AVFoundation
import Core

/// Capture microphone audio and submit complete segments to a local SenseVoice worker.
public final class Microphone {
    /// Somebody started to speak.
    public var began: () -> Void = {}
    /// Transcripts of the current phrase, best first, and whether they can still change.
    public var heard: ([String], Bool) -> Void = { _, _ in }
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
    public private(set) var active = false
    /// Sound is coming in. Right after `start` it can still be missing permissions or a language pack.
    private var local: SenseVoice?
    private var localParts = [String]()
    private var generation = 0, pending = 0
    public var recognizing: Bool { pending > 0 || gate.localActive }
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
    private var serial = 0, tops = [Int: Float]()
    private var observer: NSObjectProtocol?
    private var started = 0, opened = 0, retried = false

    public init() {}
    public static var allowed: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }
    public static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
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
            guard allowed else { return fail("需要麦克风权限") }
            if SenseVoice.installed {
                do { local = try SenseVoice() }
                catch { return fail("本地听写启动失败，请重新运行 Scripts/sense") }
                note?("recognizer SenseVoice int8")
            } else { return fail("未安装本地听写模型，请运行 Scripts/sense") }
            if active, turn == started { open() }
        }
    }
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
                    self.fail(error is Missing ? "没有可用的麦克风" : "麦克风打不开，可能被别的程序占用了")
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
            guard !retried else { return fail("麦克风打不开，可能被别的程序占用了") }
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
            fail("麦克风「\(name)」没有反应，换一个输入设备试试")
        } else if peak == 0 {
            hint("麦克风「\(name)」没有声音，看看是不是静音了")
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
                guard self.active else { return }
                self.gate.openLocal()
                self.began()
                self.voice()
            }
        case .pause:
            DispatchQueue.main.async {
                self.note?("pause")
                if let local = self.local { self.decode(local) }
            }
        }
    }
    private func decode(_ worker: SenseVoice) {
        guard let (audio, peak) = gate.endLocal() else { return }
        let turn = generation
        pending += 1
        serial += 1
        tops[serial] = peak
        let start = now()
        worker.decode(audio) { [weak self] text in
            guard let self, self.active, self.generation == turn else { return }
            self.pending -= 1
            guard let text else { return self.fail("本地听写未完成，请重新开启麦克风") }
            self.note?("SenseVoice \(Int((now()-start)*1000))ms 「\(text)」")
            if text.isEmpty {
                self.heard(["嗯"], true)
                self.next()
                self.hint("没听清完整内容，请再说一次")
                return
            }
            if Reply.noise(text) { return }
            self.localParts.append(text)
            let joined = Transcript.join(self.localParts.map { [$0] })
            self.heard(joined, !self.recognizing)
        }
    }

    /// The phrase is over. Whatever is said from now on belongs to the next one.
    public func next() {
        generation += 1
        pending = 0
        localParts = []
        _ = gate.endLocal()
        strength = tops.values.max() ?? 0
        tops = [:]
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
        local?.stop()
        local = nil
        gate.reset()
        close()
    }
}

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
    var voiced: Bool { lock.withLock { spoken } }
    private var spoken: Bool { total >= 15 && total * 5 >= (length - silence) * 3 }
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
    private var local = false
    var localActive: Bool { lock.withLock { local } }
    func openLocal() {
        lock.withLock {
            local = true
            said = recent
            recent = []
            waiting = false
            (silence, spoke, total, length, top) = (0, 0, 0, 0, 0)
        }
    }
    func endLocal() -> ([AVAudioPCMBuffer], Float)? {
        lock.withLock {
            guard local else { return nil }
            defer { clear() }
            return (said, top)
        }
    }
    private var recent = [AVAudioPCMBuffer](), waiting = false, floor: Float = 1e-5
    /// The sound of the open part, and of the one before it if that was speech. In memory, for seconds.
    private var said = [AVAudioPCMBuffer]()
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

    /// The loudness of the last step, for every fourth one.
    func reading() -> Float? {
        lock.withLock {
            defer { latest = nil }
            return latest
        }
    }
    private func clear() {
        local = false
        (recent, said) = ([], [])
        waiting = false
        (evidence, run, window) = (0, 0, 0)
    }
    func take(_ buffer: AVAudioPCMBuffer) -> Event? {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        let step = max(1, Int(buffer.format.sampleRate / 50))
        return lock.withLock {
            if local {
                if length <= 1500 { said.append(buffer) }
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
        guard local else {
            guard begins(power, bar), !waiting else { return nil }
            waiting = true
            return .onset
        }
        length += 1
        if length == 1500 { return .pause }
        top = max(top, power)
        // 25 dB below the voice is the room or the end of an echo, even where that is not quiet.
        if power > max(bar, top * 0.003) {
            (silence, spoke, total) = (0, spoke + 1, total + 1)
            return .loud
        }
        silence += 1
        // Keep short within-sentence pauses in the same recognizer request.
        guard silence == 21 else { return nil }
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
        // Once a request is on its way nothing may be dropped any more.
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
