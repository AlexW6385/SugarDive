import AVFoundation
import Core
import Speech

public enum VoiceEvent {
    case onset
    case partial(String)
    case final(String)
    case failure
}
public final class Microphone {
    private let engine = AVAudioEngine(), queue = DispatchQueue(label: "SugarDive.audio")
    private var task: SFSpeechRecognitionTask?, request: SFSpeechAudioBufferRecognitionRequest?, timer: Timer?
    private var serial = 0, observer: NSObjectProtocol?, installed = false
    public var emit: (VoiceEvent) -> Void = { _ in }
    public var active = false, offline = false, vad = true, pause = 350
    private var streaming: Streaming?
    // Labels in the front window. They bias on-device recognition and are not stored.
    public var labels = [String]()
    // Command words that a general language model tends to replace with homophones.
    public static let vocabulary = [
        "点右边的收藏", "点左边的收藏", "收藏", "下翻半页", "上翻半页", "左边的", "右边的", "右上角", "左上角", "移到", "拖到",
        "第一个", "第二个", "第三个", "停止", "聚焦", "网格",
    ]
    public init() {}
    public func start() {
        stop()
        active = true
        let generation = serial
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
            if self?.offline == true {
                DispatchQueue.main.async {
                    guard let self, self.serial == generation else { return }
                    guard allowed else {
                        self.fail()
                        return
                    }
                    self.startStreaming()
                }
                return
            }
            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    guard let self, self.serial == generation else { return }
                    guard allowed, status == .authorized else {
                        self.fail()
                        return
                    }
                    self.listen()
                }
            }
        }
    }
    private func startStreaming() {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail()
            return
        }
        let stream = Streaming()
        let generation = serial
        streaming = stream
        do {
            try stream.start(rate: format.sampleRate, pause: pause, vad: vad) { [weak self] event in
                guard let self, self.serial == generation else { return }
                if case .failure = event { self.fail() } else { self.emit(event) }
            }
            input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format)
            { buffer, _ in stream.push(buffer) }
            installed = true
            engine.prepare()
            try engine.start()
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
            ) { [weak self] _ in
                if self?.serial == generation { self?.fail() }
            }
        } catch { fail() }
    }
    private func fail() {
        stop()
        emit(.failure)
    }
    private func listen() {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
            recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else {
            fail()
            return
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail()
            return
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.contextualStrings = Microphone.vocabulary + labels
        request = r
        let generation = serial
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            if self?.serial == generation { self?.fail() }
        }
        var quiet = true
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 50), format: format) {
            [weak self] buffer, _ in
            r.append(buffer)
            guard let channel = buffer.floatChannelData?[0] else { return }
            var power: Float = 0
            for i in 0..<Int(buffer.frameLength) { power += channel[i] * channel[i] }
            let loud = power > 0.00035 * Float(buffer.frameLength)
            if loud && quiet {
                DispatchQueue.main.async { if self?.serial == generation { self?.emit(.onset) } }
            }
            quiet = !loud
        }
        installed = true
        task = recognizer.recognitionTask(with: r) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.serial == generation else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.emit(result.isFinal ? .final(text) : .partial(text))
                    if result.isFinal && self.active && self.serial == generation { self.restart() }
                } else if error != nil {
                    self.fail()
                }
            }
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            fail()
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 48, repeats: false) { [weak self] _ in self?.restart()
        }
    }
    private func restart() {
        stop()
        active = true
        listen()
    }
    public func endPhrase() { request?.endAudio() }
    public func stop() {
        active = false
        serial += 1
        timer?.invalidate()
        timer = nil
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        if installed {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
        streaming?.stop()
        streaming = nil
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
    }
}
