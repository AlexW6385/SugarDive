import AVFoundation
import Core
import Sherpa

/// X-ASR, one small model for Chinese, English and both in one sentence. It runs on this Mac and writes while
/// somebody speaks, about half a second behind.
final class Speech: @unchecked Sendable {
    /// One stretch of speech. Sound goes in, and the transcript so far comes back on the main thread.
    final class Part: Hearer, @unchecked Sendable {
        fileprivate let speech: Speech, told: (String, Bool) -> Void
        // Only touched on the queue.
        fileprivate var stream: OpaquePointer?, text = "", over = false
        fileprivate init(_ speech: Speech, _ told: @escaping (String, Bool) -> Void) {
            self.speech = speech
            self.told = told
        }
        func append(_ b: AVAudioPCMBuffer) { speech.queue.async { self.speech.feed(self, b) } }
        /// Nothing more is said. The last words come a tenth of a second later.
        func end() { speech.queue.async { self.speech.finish(self, wanted: true) } }
        func cancel() { speech.queue.async { self.speech.finish(self, wanted: false) } }
    }
    private let folder: URL
    private let queue = DispatchQueue(label: "SugarDive.speech", qos: .userInteractive)
    /// Only touched on the queue.
    private var model: OpaquePointer?
    init(_ folder: URL) { self.folder = folder }

    /// Takes one or two seconds the first time. Sound that arrives meanwhile waits. Tells what went wrong, if anything.
    func load(_ done: @escaping (String?) -> Void) {
        queue.async {
            var why: String?
            if self.model == nil {
                var text = [CChar](repeating: 0, count: 600)
                do {
                    try self.vocabulary()
                    self.model = speech_load(self.folder.path, "lib/libsherpa-onnx-c-api.dylib", 1.5, &text, 600)
                    if self.model == nil { why = String(cString: text) }
                } catch { why = "\(error)" }
            }
            DispatchQueue.main.async { done(why) }
        }
    }
    /// Gives about 330 MB back.
    func unload() {
        queue.async {
            speech_unload(self.model)
            self.model = nil
        }
    }
    /// `hints` are names to expect, see `Transcript.hints`.
    func listen(_ hints: String, _ told: @escaping (String, Bool) -> Void) -> Part {
        let part = Part(self, told)
        queue.async { part.stream = self.model.flatMap { speech_start($0, hints) } }
        return part
    }
    /// Until everything that came so far has been heard.
    func wait() { queue.sync {} }
    private func feed(_ p: Part, _ b: AVAudioPCMBuffer) {
        guard let model, let stream = p.stream, let data = b.floatChannelData?[0] else { return }
        guard speech_feed(model, stream, Int32(b.format.sampleRate), data, Int32(b.frameLength)) == 1 else { return }
        tell(p, final: false)
    }
    private func finish(_ p: Part, wanted: Bool) {
        guard !p.over else { return }
        p.over = true
        if let model, let stream = p.stream {
            if wanted { speech_finish(model, stream) }
            if wanted { tell(p, final: true) }
            speech_end(model, stream)
        } else if wanted {
            DispatchQueue.main.async { p.told("", true) }
        }
        p.stream = nil
    }
    private func tell(_ p: Part, final: Bool) {
        var text = [CChar](repeating: 0, count: 8000)
        _ = speech_text(model, p.stream, &text, 8000)
        let new = String(cString: text)
        guard final || new != p.text else { return }
        p.text = new
        DispatchQueue.main.async { p.told(new, final) }
    }

    // MARK: Vocabulary

    /// Words to expect are cut into the pieces that the model writes. The list of these pieces is in bpe.model, but
    /// the library wants it as text.
    private func vocabulary() throws {
        let file = folder.appendingPathComponent("bpe.vocab")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let data = [UInt8](try Data(contentsOf: folder.appendingPathComponent("bpe.model")))
        let lines = Speech.pieces(data).map { "\($0.text)\t\($0.score)\n" }
        guard lines.count > 1000 else { throw CocoaError(.fileReadCorruptFile) }
        try lines.joined().write(to: file, atomically: true, encoding: .utf8)
    }
    /// The first field of a SentencePiece model repeats: a piece (1) and its score (2).
    static func pieces(_ data: [UInt8]) -> [(text: String, score: Float)] {
        var out = [(text: String, score: Float)]()
        walk(data[...]) { field, body in
            guard field == 1 else { return }
            var text = "", score: Float = 0
            walk(body) { field, value in
                if field == 1 { text = String(decoding: value, as: UTF8.self) }
                if field == 2, value.count == 4 {
                    score = Float(bitPattern: value.reversed().reduce(0) { $0 << 8 | UInt32($1) })
                }
            }
            out.append((text, score))
        }
        return out
    }
    private static func walk(_ data: ArraySlice<UInt8>, _ each: (Int, ArraySlice<UInt8>) -> Void) {
        var i = data.startIndex
        func number() -> Int {
            var n = 0, shift = 0
            while i < data.endIndex, shift < 60 {
                n |= Int(data[i] & 0x7F) << shift
                shift += 7
                i += 1
                if data[i - 1] < 0x80 { break }
            }
            return n
        }
        while i < data.endIndex {
            let tag = number()
            let size: Int
            switch tag & 7 {
            case 0: size = 0; _ = number()
            case 1: size = 8
            case 2: size = number()
            case 5: size = 4
            default: return
            }
            guard size >= 0, size <= data.endIndex - i else { return }
            each(tag >> 3, data[i..<i + size])
            i += size
        }
    }
}
