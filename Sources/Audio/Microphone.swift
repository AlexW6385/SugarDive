import AVFoundation
import Core
import Speech

/// Listens until told to stop. While it is quiet only the loudness is measured. Speech opens a
/// recognition request, which also gets the half second before it, so the first syllable is not lost.
/// A short pause closes the request, because a closed one answers much sooner. If the person goes on,
/// the next part is added to the same phrase.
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
    /// Names on screen and command words. They bias the on-device recognizer and are not stored.
    public var vocabulary: () -> [String] = { [] }
    /// The same for the English one.
    public var englishVocabulary: () -> [String] = { [] }
    /// What the English recognizer makes of the current phrase. Comes shortly after the Chinese transcript.
    public var heardEnglish: (English) -> Void = { _ in }
    /// It still listens to a part of this phrase.
    public var hearingEnglish: Bool { !translating.isEmpty }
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
    /// Chinese hears English names as well.
    private static let chinese = Locale(identifier: "zh-CN")
    private var recognizer = SFSpeechRecognizer(locale: chinese)
    /// A recognizer knows one language. Each part of a phrase goes to this one as well when it is over.
    private static let american = Locale(identifier: "en-US")
    private var second = SFSpeechRecognizer(locale: american), asked = false
    private var translating = [Int: SFSpeechRecognitionTask]()
    private var foreign = [Int: (text: String, surer: Bool, score: Float, chinese: Float)]()
    private struct Part {
        let id: Int, task: SFSpeechRecognitionTask, opened: Double, versions: [String], done: Bool
    }
    /// Of the current phrase, in the order they were spoken, and how loud each one was.
    private var parts = [Int: Part](), serial = 0, tops = [Int: Float]()
    private var observer: NSObjectProtocol?, failures = [Double]()
    private var started = 0, opened = 0, retried = false

    public init() {}
    public static var allowed: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }
    public static func request() async -> Bool {
        let sound = await AVCaptureDevice.requestAccess(for: .audio)
        let speech = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        return sound && speech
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
            guard allowed else { return fail("需要麦克风和语音识别权限") }
            if !ready { await install() }
            if active, turn == started { open() }
            // Chinese works without it, so nobody waits for this.
            if !secondReady, !asked {
                asked = true
                await installSecond()
            }
        }
    }
    private var secondReady: Bool {
        second?.supportsOnDeviceRecognition == true && second?.isAvailable == true
    }
    private func installSecond() async {
        #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let module = DictationTranscriber(locale: Microphone.american, preset: .shortDictation)
                do {
                    try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
                } catch { note?("english download \(error)") }
                second = SFSpeechRecognizer(locale: Microphone.american)
            }
        #endif
        note?("english ready \(secondReady)")
        if !secondReady { hint("英文听写包没装好，现在只听中文。可在「系统设置 › 键盘 › 听写」里添加英文") }
    }
    private static func sureness(_ t: SFTranscription?) -> Float {
        guard let s = t?.segments, !s.isEmpty else { return 0 }
        return s.map(\.confidence).reduce(0, +) / Float(s.count)
    }
    /// Has the sound of one part heard as English. Whatever goes wrong here only means that there is no English.
    private func translate(_ id: Int, _ sound: [AVAudioPCMBuffer], against chinese: Float) {
        guard secondReady, let second, translating[id] == nil else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = false
        request.contextualStrings = englishVocabulary()
        let begun = now()
        let task = second.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.translating[id] != nil, error != nil || result?.isFinal == true else { return }
                self.translating[id] = nil
                let text = result?.bestTranscription.formattedString ?? ""
                let sure = Microphone.sureness(result?.bestTranscription)
                self.note?(
                    "part \(id) english「\(text)」 \(String(format: "%.2f", sure)), chinese \(String(format: "%.2f", chinese)), \(Int((now() - begun) * 1000)) ms \(error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "")"
                )
                guard !text.isEmpty else { return }
                self.foreign[id] = (text, sure >= 0.5 && sure > chinese + 0.05, sure, chinese)
                self.tellEnglish()
            }
        }
        translating[id] = task
        for b in sound { request.append(b) }
        request.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.translating[id] === task else { return }
            self.translating[id] = nil
            self.note?("part \(id) english took too long")
            task.cancel()
        }
    }
    private func tellEnglish() {
        let list = foreign.sorted { $0.key < $1.key }.map(\.value)
        let english = English(list.map(\.text).joined(separator: " "), surer: list.allSatisfy(\.surer),
            score: list.map(\.score).reduce(0, +) / Float(max(1, list.count)),
            chinese: list.map(\.chinese).reduce(0, +) / Float(max(1, list.count)))
        heardEnglish(english)
        // The Chinese recognizer can find no words at all in English.
        if english.request, parts.values.allSatisfy({ $0.versions.isEmpty }) { heard([english.text], true) }
    }
    private var ready: Bool {
        recognizer?.supportsOnDeviceRecognition == true && recognizer?.isAvailable == true
    }
    /// Chinese dictation is a part of macOS that has to be downloaded once.
    private func install() async {
        #if compiler(>=6.2)
            guard #available(macOS 26, *) else { return }
            hint("正在下载系统的中文听写包，只需要一次…")
            let module = DictationTranscriber(locale: Microphone.chinese, preset: .shortDictation)
            do {
                try await AssetInventory.assetInstallationRequest(supporting: [module])?.downloadAndInstall()
            } catch { note?("download \(error)") }
            recognizer = SFSpeechRecognizer(locale: Microphone.chinese)
            if active, ready { hint("中文听写包装好了，直接说") }
        #endif
    }
    private func fail(_ why: String) {
        stop()
        failed(why)
    }
    private func open() {
        guard ready else { return fail("这台 Mac 还没有中文听写包，请在「系统设置 › 键盘 › 听写」里添加中文") }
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
    /// Usually the sound comes from the gate while somebody speaks. `again` is a part that was kept.
    private func begin(again: (id: Int, sound: [AVAudioPCMBuffer])? = nil) {
        guard active, let recognizer else { return }
        if again == nil { serial += 1 }
        let id = again?.id ?? serial
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        request.contextualStrings = again == nil ? vocabulary() : []
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.active else { return }
                let over = error != nil || result?.isFinal == true
                // A request that has ended hears nothing more, so the next word needs a new one.
                if over { self.gate.drop(request) }
                let sound = over ? self.gate.kept(request) : nil
                self.note?(
                    "part \(id) final \(result?.isFinal == true) \(result?.transcriptions.map(\.formattedString) ?? []) \(error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "")"
                )
                guard let part = self.parts[id] else { return }
                var versions = [String]()
                for t in result?.transcriptions ?? [] where !t.formattedString.isEmpty {
                    if !versions.contains(t.formattedString) { versions.append(t.formattedString) }
                }
                if versions.isEmpty { versions = part.versions }
                // Before the update, which can end the phrase.
                if over, again == nil, let sound, versions.isEmpty || !Reply.noise(versions[0]) {
                    self.translate(id, sound, against: Microphone.sureness(result?.bestTranscription))
                }
                self.update(id, versions, over)
                if over, versions.isEmpty {
                    // Now and then the recognizer finds nothing in a clear phrase, but does the second time.
                    if let sound, again == nil, error.map({ ($0 as NSError).code == 1110 }) ?? true {
                        self.begin(again: (id, sound))
                    } else if sound != nil || again != nil {
                        self.hint("听到了声音，但没听出字，再说一次")
                    }
                }
                if let error { self.judge(error as NSError) }
            }
        }
        parts[id] = Part(id: id, task: task, opened: now(), versions: [], done: false)
        if let again {
            note?("part \(id) once more")
            for b in again.sound { request.append(b) }
            request.endAudio()
        } else {
            gate.open(request)
            began()
        }
    }
    /// Most errors only mean that there were no words, as after a cough. The others must not pass in
    /// silence, because then nothing that is said has any effect.
    private func judge(_ e: NSError) {
        switch (e.domain, e.code) {
        case ("kAFAssistantErrorDomain", 1110), ("kAFAssistantErrorDomain", 216), ("kLSRErrorDomain", 301):
            break
        case ("kLSRErrorDomain", 201): fail("系统的听写关着，请在「系统设置 › 键盘 › 听写」里打开")
        case ("kAFAssistantErrorDomain", 1700): fail("需要语音识别权限")
        default:
            failures = failures.filter { now() - $0 < 20 } + [now()]
            if failures.count > 3 { fail("系统的语音识别一直出错（\(e.code)），已停止听") }
        }
    }
    private func update(_ id: Int, _ versions: [String], _ done: Bool) {
        if done, Reply.noise(versions.first ?? "") {
            parts[id] = nil
        } else if let p = parts[id] {
            let versions = done ? Transcript.final(versions, after: p.versions.first) : versions
            parts[id] = Part(id: id, task: p.task, opened: p.opened, versions: versions, done: done)
        }
        let list = parts.values.sorted { $0.id < $1.id }
        let whole = Transcript.join(list.map(\.versions).filter { !$0.isEmpty })
        if !whole.isEmpty { heard(whole, list.allSatisfy(\.done)) }
    }
    /// The phrase is over. Whatever is said from now on belongs to the next one.
    public func next() {
        finish()
        strength = parts.values.filter { !$0.versions.isEmpty }.compactMap { tops[$0.id] }.max() ?? 0
        tops = [:]
        let old = parts
        parts = [:]
        for p in old.values where !p.done { p.task.cancel() }
        let late = translating
        translating = [:]
        foreign = [:]
        for task in late.values { task.cancel() }
    }
    /// Asks for the final transcript of what was said so far.
    private func finish() {
        let (request, top) = gate.close()
        guard let request else { return }
        tops[serial] = top
        request.endAudio()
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
        gate.discardRecording()
        close()
        failures = []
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
            ended = nil
            (pieces, peak, sum, samples) = (0, 0, 0, 0)
            (silence, spoke, total, length, top) = (0, 0, 0, 0, 0)
            floor = 1e-5
            latest = nil
            count = Count()
            steps = []
        }
    }
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recent = [AVAudioPCMBuffer](), waiting = false, floor: Float = 1e-5
    /// The sound of the open part, and of the one before it if that was speech. In memory, for seconds.
    private var said = [AVAudioPCMBuffer]()
    private var ended: (request: SFSpeechAudioBufferRecognitionRequest, sound: [AVAudioPCMBuffer])?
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

    func open(_ new: SFSpeechAudioBufferRecognitionRequest) {
        lock.withLock {
            for b in recent { new.append(b) }
            // A quarter of a second before the first loud step is enough for listening again.
            let short = Int(
                0.45 * (recent.last?.format.sampleRate ?? 0) / Double(recent.last?.frameLength ?? 1))
            (said, recent) = (recent.suffix(short), [])
            request = new
            waiting = false
            (silence, spoke, total, length, top) = (0, 0, 0, 0, 0)
        }
    }
    /// The request has ended by itself.
    func drop(_ old: SFSpeechAudioBufferRecognitionRequest) {
        lock.withLock { if request === old { clear() } }
    }
    /// What was said in a part, if it was speech.
    func kept(_ part: SFSpeechAudioBufferRecognitionRequest) -> [AVAudioPCMBuffer]? {
        lock.withLock {
            guard let e = ended, e.request === part else { return nil }
            ended = nil
            return e.sound
        }
    }
    func discardRecording() {
        lock.withLock { ended = nil }
    }
    /// The loudness of the last step, for every fourth one.
    func reading() -> Float? {
        lock.withLock {
            defer { latest = nil }
            return latest
        }
    }
    /// The request that was open, and the loudest moment in it.
    func close() -> (SFSpeechAudioBufferRecognitionRequest?, Float) {
        lock.withLock {
            defer { clear() }
            return (request, top)
        }
    }
    private func clear() {
        // Longer than any phrase would be a video or a conversation.
        if let request, spoken, length < 400 { ended = (request, said) }
        request = nil
        (recent, said) = ([], [])
        waiting = false
        (evidence, run, window) = (0, 0, 0)
    }
    func take(_ buffer: AVAudioPCMBuffer) -> Event? {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        let step = max(1, Int(buffer.format.sampleRate / 50))
        return lock.withLock {
            if let request {
                request.append(buffer)
                if length < 400 { said.append(buffer) }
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
        guard request != nil else {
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
        // Keep short within-sentence pauses in the same recognizer request.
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
