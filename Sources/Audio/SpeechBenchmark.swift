import Core
import Speech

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
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
            let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
            recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else { print("On-device zh-CN speech unavailable"); return false }

        func replay(_ sample: Sample, _ hints: [String]) async -> ([String], Int) {
            let request = SFSpeechURLRecognitionRequest(url: root.appendingPathComponent(sample.file))
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            request.addsPunctuation = false
            request.contextualStrings = hints
            let start = now()
            var versions: [String]?
            let task = recognizer.recognitionTask(with: request) { result, error in
                guard result?.isFinal == true || error != nil else { return }
                let words = result?.transcriptions.map(\.formattedString) ?? []
                DispatchQueue.main.async { versions = words }
            }
            while versions == nil && now() - start < 15 { try? await Task.sleep(nanoseconds: 10_000_000) }
            task.cancel()
            return (versions ?? [], Int((now() - start) * 1000))
        }
        func normalized(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let warm = await replay(dataset.samples[0], [])
        print("warmup ok=\(!warm.0.isEmpty) ms=\(warm.1)")
        var old = Words.spoken
        for app in dataset.apps.prefix(10) { old += ["切换到" + app, "打开" + app] }
        for name in dataset.names where (1...14).contains(name.count) { old += ["点" + name, name] }
        let current = Transcript.expected(dataset.names, apps: dataset.apps)
        var successful = true
        for (mode, hints) in [("plain", []), ("baseline", Array(old.prefix(100))), ("current", current)] {
            var exact = 0, any = 0, errors = 0, times = [Int]()
            for (index, sample) in dataset.samples.enumerated() {
                let (words, ms) = await replay(sample, hints)
                let list = words.map(normalized)
                let expected = normalized(sample.text)
                if list.first == expected { exact += 1 }
                if list.contains(expected) { any += 1 }
                if list.isEmpty { errors += 1; successful = false }
                print("\(mode) case=\(index + 1) exact=\(list.first == expected) any=\(list.contains(expected)) ms=\(ms)")
                times.append(ms)
            }
            times.sort()
            let n = times.count
            print("\(mode) exact=\(exact)/\(n) any=\(any)/\(n) empty=\(errors) p50=\(times[(n-1)/2]) p95=\(times[(95*n-1)/100]) ms")
        }
        return successful
    }
}
