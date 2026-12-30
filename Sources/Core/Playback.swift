import Foundation

extension Finder {
    /// Read only the current clock. A requested position in history is not a measurement.
    func playbackAnswer(_ words: String) -> String? {
        let q = key(words)
        let timing = ["时长", "视频一共多长", "进度条是", "进度是多少", "播放到哪", "视频有多长",
                      "video duration", "how long is the video", "playback position"]
        guard timing.contains(where: q.contains),
              ["多少","多长","到哪","how long","what is","what s"].contains(where: q.contains),
              !["跳到","拖到","输入","搜索","search","type "].contains(where: q.contains) else { return nil }
        guard let clock = playing else { return "I can’t read the playback position and duration on this screen." }
        func format(_ v: Double) -> String { String(format: "%d:%02d", Int(v) / 60, Int(v) % 60) }
        return "Playback \(format(clock.at)) / \(format(clock.total)) (\(Int((clock.at * 100 / clock.total).rounded()))%)"
    }

    /// Only whole requests for an absolute position. Ignore titles, quoted text and questions.
    func playbackRequest(_ text: String) -> Outcome? {
        let q = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:那|你|请|把|给我|帮我|直接|这个|一下|先)*(?:播放进度条?|视频进度条?|视频|进度条|进度|影片|播放)?(?:拖拖?|调|切|跳转|跳|拉|快进|退|回退|回|移动)(?:一下)?到(?:第)?([零一二两三四五六七八九十百0-9]+分钟(?:[零一二两三四五六七八九十百0-9]+秒)?|[零一二两三四五六七八九十百0-9]+秒|百分之[零一二两三四五六七八九十百0-9]+|[0-9]+[%％]|[0-9]{1,3}:[0-5][0-9]|零|0|开头|中间|一半)(?:吧|啊|呀)?[。！!]?$"#
        guard q.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let bar = progressSlider
        guard playing != nil || bar != nil || q.contains("进度") || q.contains("视频") else { return nil }
        let unavailable = Outcome.blocked("Can’t verify a playback target and duration")
        let raw = q.replacingOccurrences(of: "百分之百", with: "100%")
            .replacingOccurrences(of: "百分之", with: "")
        let digits = Transcript.digits(raw).replacingOccurrences(of: "零", with: "0")
        let numbers = digits.split { !$0.isNumber }.compactMap { Int($0) }
        let spot: String
        if q.contains("一半") || q.contains("中间") { spot = "50%" }
        else if q.contains("开头") { spot = "0%" }
        else if let n = numbers.first, (0...9999).contains(n) {
            if q.contains("分钟") || q.contains(":") {
                let sec = numbers.dropFirst().first ?? 0
                guard sec < 60 else { return unavailable }
                spot = String(format: "%d:%02d", n, sec)
            } else if q.contains("秒") { spot = String(format: "%d:%02d", n / 60, n % 60) }
            else { spot = "\(n)%" }
        } else { return unavailable }
        guard Chord.share(spot, of: playing?.total ?? 86_400) != nil else { return unavailable }
        if let bar { return .act(Plan(Action(.slide, text: spot), bar)) }
        return seek(spot) ?? unavailable
    }
}
