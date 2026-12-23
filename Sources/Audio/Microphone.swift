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
    /// Somebody spoke, but no words came out of it.
    public var unclear: () -> Void = {}
    /// What happens in here, step by step. Only set to find a problem.
    public var note: ((String) -> Void)?
    /// Names on screen and command words. They bias the on-device recognizer and are not stored.
    public var vocabulary: () -> [String] = { [] }
    public private(set) var active = false

    private let engine = AVAudioEngine(), gate = VoiceGate(),
        queue = DispatchQueue(label: "SugarDive.sound", qos: .userInteractive)
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private struct Part {
        let id: Int, task: SFSpeechRecognitionTask, opened: Double, versions: [String], done: Bool
    }
    /// Of the current phrase, in the order they were spoken.
    private var parts = [Int: Part](), serial = 0
    private var observer: NSObjectProtocol?, sink: AVAudioSinkNode?, failures = [Double]()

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
        Task { @MainActor in
            guard await Microphone.request() else {
                stop()
                failed("需要麦克风和语音识别权限")
                return
            }
            if active { open() }
        }
    }
    private func open() {
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            stop()
            failed("这台 Mac 还没有中文听写语言包，请在系统设置的「键盘 › 听写」里添加")
            return
        }
        do { try capture() } catch {
            stop()
            failed(error is Missing ? "没有可用的麦克风" : "麦克风打不开")
        }
    }
    private struct Missing: Error {}
    private func capture() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)
        else { throw Missing() }
        gate.close()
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
        self.sink = sink
        opened += 1
        note?(
            "open \(Int(format.sampleRate)) Hz, \(format.channelCount) ch, \(AVCaptureDevice.default(for: .audio)?.localizedName ?? "?")"
        )
        // Plugging in headphones stops the engine. Pick up the new device and go on.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) {
            [weak self] _ in
            guard let self, self.active else { return }
            // Some devices also announce a change when they start, although nothing is different.
            let new = self.engine.inputNode.outputFormat(forBus: 0)
            let same = new.sampleRate == format.sampleRate && new.channelCount == format.channelCount
            self.note?("configuration changed, running \(self.engine.isRunning), same \(same)")
            if self.engine.isRunning, same { return }
            self.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if self.active { self.open() } }
        }
        engine.prepare()
        try engine.start()
    }
    /// How often the microphone was opened, and what arrived since the last question.
    private var opened = 0
    public func report() -> String {
        defer { gate.count = .init() }
        return "opened \(opened) times, \(gate.count), floor \(gate.background)"
    }
    /// For checks: opens the microphone for a moment, without recognizing anything.
    public func probe(_ seconds: Double) async -> String {
        active = true
        defer { stop() }
        do { try capture() } catch { return "failed: \(error)" }
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        return report()
    }
    private func take(_ buffer: AVAudioPCMBuffer) {
        let event = gate.take(buffer)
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
                self.gate.close()?.endAudio()
            }
        }
    }
    /// For checks: sound from a file takes the same way as sound from the microphone.
    public func rehearse(_ buffer: AVAudioPCMBuffer) {
        active = true
        take(buffer)
    }
    private func begin() {
        guard active, let recognizer else { return }
        serial += 1
        let id = serial
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        request.contextualStrings = Array(vocabulary().prefix(100))
        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.active else { return }
                // A request that has ended hears nothing more, so the next word needs a new one.
                if error != nil || result?.isFinal == true { self.gate.drop(request) }
                self.note?(
                    "part \(id) final \(result?.isFinal == true) \(result?.transcriptions.map(\.formattedString) ?? []) \(error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" } ?? "")"
                )
                guard let part = self.parts[id] else { return }
                if let result {
                    var seen = Set<String>()
                    let versions = result.transcriptions.map(\.formattedString).filter {
                        !$0.isEmpty && seen.insert($0).inserted
                    }
                    self.update(id, versions.isEmpty ? part.versions : versions, result.isFinal)
                } else if error != nil {
                    // A cough ends in an error too, so one says little. Several in a row do.
                    self.failures =
                        self.failures.filter { now() - $0 < 20 } + (part.versions.isEmpty ? [] : [now()])
                    if part.versions.isEmpty {
                        self.parts[id] = nil
                        if self.gate.voiced { self.unclear() }
                    }
                    self.update(id, part.versions, true)
                    if self.failures.count > 5 {
                        self.stop()
                        self.failed("语音识别一直出错，已停止听")
                    }
                }
            }
        }
        parts[id] = Part(id: id, task: task, opened: now(), versions: [], done: false)
        gate.open(request)
        began()
    }
    private func update(_ id: Int, _ versions: [String], _ done: Bool) {
        if let p = parts[id] {
            parts[id] = Part(id: id, task: p.task, opened: p.opened, versions: versions, done: done)
        }
        let list = parts.values.sorted { $0.id < $1.id }
        let whole = Transcript.join(list.map(\.versions).filter { !$0.isEmpty })
        if !whole.isEmpty { heard(whole, list.allSatisfy(\.done)) }
    }
    /// The phrase is over. Whatever is said from now on belongs to the next one.
    public func next() {
        let old = parts
        parts = [:]
        gate.close()?.endAudio()
        for p in old.values where !p.done { p.task.cancel() }
    }
    /// Asks for the final transcript of the current phrase.
    public func finish() { gate.close()?.endAudio() }
    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let sink {
            engine.stop()
            engine.disconnectNodeInput(sink)
            engine.detach(sink)
        }
        sink = nil
    }
    public func stop() {
        active = false
        next()
        close()
        failures = []
    }
}

/// Decides whether somebody speaks, and keeps the last moments of sound.
final class VoiceGate: @unchecked Sendable {
    enum Event { case loud, onset, pause }
    /// What arrived so far, for checks.
    struct Count { var buffers = 0, steps = 0, loud = 0, power: Float = 0 }
    var count = Count()
    var background: Float { lock.withLock { floor } }
    /// At least a syllable was in the part that ended last.
    var voiced: Bool { lock.withLock { total >= 8 } }
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recent = [AVAudioPCMBuffer](), waiting = false, floor: Float = 1e-5
    /// Loudness is judged in steps of 20 ms, however long the buffers are. These count steps.
    private var run = 0, silence = 0, spoke = 0, total = 0
    private var latest: Float?
    private var sum: Float = 0, samples = 0

    func open(_ new: SFSpeechAudioBufferRecognitionRequest) {
        lock.withLock {
            for b in recent { new.append(b) }
            recent = []
            request = new
            waiting = false
            (silence, spoke, total) = (0, 0, 0)
        }
    }
    /// The request has ended by itself.
    func drop(_ old: SFSpeechAudioBufferRecognitionRequest) {
        lock.withLock {
            guard request === old else { return }
            request = nil
            recent = []
            waiting = false
            run = 0
        }
    }
    /// The loudness of the last step, for every fourth one.
    func reading() -> Float? {
        lock.withLock {
            defer { latest = nil }
            return latest
        }
    }
    @discardableResult func close() -> SFSpeechAudioBufferRecognitionRequest? {
        lock.withLock {
            defer {
                request = nil
                recent = []
                waiting = false
                run = 0
            }
            return request
        }
    }
    func take(_ buffer: AVAudioPCMBuffer) -> Event? {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return nil }
        let step = max(1, Int(buffer.format.sampleRate / 50))
        return lock.withLock {
            if let request { request.append(buffer) } else { keep(buffer) }
            count.buffers += 1
            var out: Event?
            for i in 0..<Int(buffer.frameLength) {
                sum += data[i] * data[i]
                samples += 1
                guard samples == step else { continue }
                let loud = level(sum / Float(step))
                count.steps += 1
                count.loud += loud ? 1 : 0
                count.power = max(count.power, sum / Float(step))
                if count.steps % 4 == 0 { latest = sum / Float(step) }
                (sum, samples) = (0, 0)
                if let e = hear(loud), e != .loud || out == nil { out = e }
            }
            return out
        }
    }
    private func hear(_ loud: Bool) -> Event? {
        guard request != nil else {
            // A click of the mouse is shorter than any syllable.
            run = loud ? run + 1 : 0
            guard run >= 3, !waiting else { return nil }
            waiting = true
            return .onset
        }
        if loud {
            (silence, spoke, total) = (0, spoke + 1, total + 1)
            return .loud
        }
        silence += 1
        // 160 ms: long enough to be the end of a word, short enough not to be noticed.
        guard silence >= 8, spoke >= 3 else { return nil }
        (silence, spoke) = (0, 0)
        return .pause
    }
    /// The first syllable is over before anybody knows that it was one, so half a second is kept.
    private func keep(_ buffer: AVAudioPCMBuffer) {
        recent.append(buffer)
        let limit = Int(0.5 * buffer.format.sampleRate / Double(buffer.frameLength)) + 1
        // Once a request is on its way nothing may be dropped any more.
        if !waiting, recent.count > limit { recent.removeFirst(recent.count - limit) }
    }
    /// Compares with a background level that follows quiet sound quickly and loud sound slowly. A soft
    /// voice in front of a laptop can be as low as 0.002, so in a quiet room little is enough.
    func level(_ power: Float) -> Bool {
        floor = power < floor ? floor * 0.8 + power * 0.2 : min(floor * 1.004, 1e-3)
        return power > min(max(floor * 6, 2e-6), 4e-4)
    }
}
