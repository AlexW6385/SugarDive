import Core
import AVFoundation

/// Offline, labeled WAV replay. Does not open a microphone, speak, or submit any commands.
@MainActor public enum SpeechBenchmark {
    private struct Sample: Decodable { let file: String, text: String }
    private struct Dataset: Decodable { let names: [String], apps: [String], samples: [Sample] }

    /// Old samples from the repository's historical Scripts/speech-bench (ce07386^).
    private static let legacy = Dataset(
        names: ["分享", "收藏", "搜索", "备注", "Star", "项目", "目标文件夹"],
        apps: ["Notes", "Calculator", "TextEdit"],
        samples: [
            "点右边的收藏", "点左边的收藏", "下翻半页", "停止", "第二个", "点右边不左边的", "打开算了", "选择Star", "移到右上角", "不要删除",
        ].enumerated().map { Sample(file: "\($0.offset + 1).wav", text: $0.element) })

    public static func run(_ directory: String) async -> Bool {
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        let manifest = root.appendingPathComponent("samples.json")
        let dataset: Dataset
        if FileManager.default.fileExists(atPath: manifest.path) {
            do { dataset = try JSONDecoder().decode(Dataset.self, from: Data(contentsOf: manifest)) }
            catch { print("Invalid samples.json"); return false }
        } else { dataset = legacy }
        guard !dataset.samples.isEmpty, dataset.samples.allSatisfy({
            !$0.file.contains("/") && $0.file.lowercased().hasSuffix(".wav") && !$0.text.isEmpty
                && FileManager.default.fileExists(atPath: root.appendingPathComponent($0.file).path)
        }) else { print("Missing WAV files or labels"); return false }
        do {
            let worker = try SenseVoice()
            defer { worker.stop() }
            var exact = 0
            for sample in dataset.samples {
                let file = try AVAudioFile(forReading: root.appendingPathComponent(sample.file))
                guard file.processingFormat.channelCount == 1, file.length > 0,
                    Double(file.length) <= file.processingFormat.sampleRate * 32,
                    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
                else { return false }
                try file.read(into: buffer)
                let start = now()
                let text: String? = await withCheckedContinuation { continuation in
                    worker.decode([buffer]) { continuation.resume(returning: $0) }
                }
                guard let text else { return false }
                if key(text) == key(sample.text) { exact += 1 }
                print("\(sample.file) \(Int((now() - start) * 1000)) ms \(text)")
            }
            print("SenseVoice exact=\(exact)/\(dataset.samples.count)")
            return true
        } catch { print(error); return false }
    }
}
