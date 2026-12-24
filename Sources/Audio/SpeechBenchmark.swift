import AVFoundation
import Core

/// How well and how fast the recognizer writes down recorded sentences. The folder holds WAV files and samples.json,
/// which Tests/record.html makes. Opens no microphone and does nothing on the screen.
@MainActor public enum SpeechBenchmark {
    private struct Sample: Decodable { let file: String, text: String }
    private struct Dataset: Decodable { let names: [String], apps: [String], samples: [Sample] }

    public static func run(_ directory: String, _ model: URL) async -> Bool {
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        guard let data = try? Data(contentsOf: root.appendingPathComponent("samples.json")),
            let set = try? JSONDecoder().decode(Dataset.self, from: data)
        else { print("no samples.json in \(directory)"); return false }
        let speech = Speech(model)
        let start = now()
        if let why = await withCheckedContinuation({ c in speech.load { c.resume(returning: $0) } }) {
            print("cannot load: \(why)")
            return false
        }
        print("loaded in \(ms(since: start)) ms")
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        for (mode, hints) in [("without hints", ""), ("with hints", Transcript.hints(set.names, apps: set.apps))] {
            var right = 0, times = [Int]()
            for sample in set.samples {
                guard let sound = read(root.appendingPathComponent(sample.file)) else {
                    print("cannot read \(sample.file)")
                    return false
                }
                let (raw, spent) = await listen(speech, hints, sound)
                let text = Transcript.tidy(raw, names: set.apps + set.names)
                let ok = plain(text) == plain(sample.text)
                if ok { right += 1 } else { print("  \(sample.file) wanted「\(sample.text)」 heard「\(text)」") }
                times.append(spent)
            }
            times.sort()
            print("\(mode): \(right) of \(set.samples.count), the last words take \(times[times.count / 2]) ms after a pause, \(times.last!) at most")
        }
        speech.unload()
        return true
    }
    private static func ms(since start: Double) -> Int { Int((now() - start) * 1000) }
    /// The transcript, and how long the end of it took once all the sound was there.
    private static func listen(_ speech: Speech, _ hints: String, _ sound: [AVAudioPCMBuffer]) async -> (String, Int) {
        var ended = 0.0
        let text = await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            let part = speech.listen(hints) { text, over in if over { c.resume(returning: text) } }
            for b in sound { part.append(b) }
            speech.wait()
            ended = now()
            part.end()
        }
        return (text, ms(since: ended))
    }
    /// In pieces of 10 ms, as the microphone delivers them.
    private static func read(_ file: URL) -> [AVAudioPCMBuffer]? {
        guard let f = try? AVAudioFile(forReading: file) else { return nil }
        var out = [AVAudioPCMBuffer]()
        while f.framePosition < f.length {
            guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.fileFormat.sampleRate / 100)),
                (try? f.read(into: b)) != nil, b.frameLength > 0
            else { break }
            out.append(b)
        }
        return out
    }
}
