import CryptoKit
import Foundation

/// Downloads the model and its server when the app is opened for the first time. Scripts/model does the same
/// for people who build it themselves, with the same files and checksums.
enum Installer {
    /// A line for the person and how much is done, from 0 to 1. Nil when that is not known.
    typealias Told = @Sendable (String, Double?) -> Void
    private struct Piece {
        let url: String, file: String, sum: String
    }
    // llama.cpp, and Qwen3.5 4B in 4 bits from the Ollama library, whose addresses are the checksums.
    private static let server = Piece(
        url: "https://github.com/ggml-org/llama.cpp/releases/download/b13638/llama-b13638-bin-macos-arm64.tar.gz",
        file: "server.tgz", sum: "39eb218b6bc096a6697427407d19c45969eb9e2f7eb4e1d1bb767f7807746c0a")
    private static let weights = Piece(
        url:
            "https://registry.ollama.ai/v2/library/qwen3.5/blobs/sha256:a9d0a3e1d8c91732a3812becd31f8d4a8ff57414903f226306069f0437e2ac50",
        file: "weights.gguf", sum: "a9d0a3e1d8c91732a3812becd31f8d4a8ff57414903f226306069f0437e2ac50")

    // sherpa-onnx, which runs the speech recognizer, and X-ASR itself. Sources/Sherpa only fits this version.
    private static let library = Piece(
        url:
            "https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.4/sherpa-onnx-v2.0.4-osx-arm64-shared-no-tts-lib.tar.bz2",
        file: "speech-library.tbz", sum: "2862e2cbd00c5a94e1a939b48f56b9d15f3a7361535e63deb92937d1928539b5")
    private static let recognizer = Piece(
        url:
            "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-int8-2026-06-05.tar.bz2",
        file: "speech-model.tbz", sum: "14919f03b74d9001fc8f2689c2ab1ea42c436db269e8c809144492f41612bfff")

    static func run(into folder: URL, told: @escaping Told) async throws {
        let fm = FileManager.default
        let programs = folder.appendingPathComponent("server")
        try fm.createDirectory(at: programs, withIntermediateDirectories: true)
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        let whole = !fm.fileExists(atPath: folder.appendingPathComponent(weights.file).path)
        if let free, free < (whole ? 4_000_000_000 : 1_000_000_000) { throw Trouble.space }
        told("Preparing model download…", nil)
        let speech = folder.appendingPathComponent("speech")
        if !fm.fileExists(atPath: speech.path) {
            // Moved into place as a whole, so that half of it never looks complete.
            let part = folder.appendingPathComponent("speech.part")
            try? fm.removeItem(at: part)
            try fm.createDirectory(at: part, withIntermediateDirectories: true)
            for piece in [library, recognizer] {
                let archive = try await get(piece, folder, "Downloading speech recognition model", told: told)
                guard try await unpack(archive, part) else { throw Trouble.damaged }
                try? fm.removeItem(at: archive)
            }
            try fm.moveItem(at: part, to: speech)
        }
        let archive = try await get(server, folder, "Preparing model download", told: told)
        guard try await unpack(archive, programs) else { throw Trouble.damaged }
        _ = try await get(weights, folder, "Downloading 2.6 GB model for first use", told: told)
    }
    enum Trouble: Error { case space, damaged, refused(Int) }

    private static func get(_ piece: Piece, _ folder: URL, _ name: String, told: @escaping Told) async throws -> URL {
        let file = folder.appendingPathComponent(piece.file)
        if FileManager.default.fileExists(atPath: file.path) {
            if try await sum(file) == piece.sum { return file }
            try FileManager.default.removeItem(at: file)
        }
        let part = folder.appendingPathComponent(piece.file + ".part")
        // Goes on where it stopped, also after the app was closed in between.
        var tries = 0
        while true {
            do {
                try await Fetch(part) { told("\(name) \($0)", $1) }.run(URL(string: piece.url)!)
                break
            } catch let e as URLError where tries < 5 && e.code != .cancelled {
                tries += 1
                told("Connection lost. Retrying…", nil)
                try await Task.sleep(nanoseconds: UInt64(tries) * 2_000_000_000)
            }
        }
        told("Checking downloads…", 1)
        guard try await sum(part) == piece.sum else {
            try? FileManager.default.removeItem(at: part)
            throw Trouble.damaged
        }
        try FileManager.default.moveItem(at: part, to: file)
        return file
    }
    private static func sum(_ file: URL) async throws -> String {
        try await Task.detached {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var hash = SHA256()
            while try autoreleasepool(invoking: {
                guard let data = try handle.read(upToCount: 4 << 20), !data.isEmpty else { return false }
                hash.update(data: data)
                return true
            }) {}
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }
    private static func unpack(_ archive: URL, _ folder: URL) async throws -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        p.arguments = ["-xf", archive.path, "-C", folder.path, "--strip-components", "1"]
        return try await withCheckedThrowingContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { c.resume(throwing: error) }
        }
    }
}

/// One download into a file that may already hold the beginning.
private final class Fetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: URL, told: Installer.Told
    // Only touched on the queue of the session, which runs one thing at a time.
    private var handle: FileHandle?, over: CheckedContinuation<Void, Error>?, trouble: Error?
    private var got: Int64 = 0, all: Int64 = 0, shown = "", complete = false
    init(_ file: URL, _ told: @escaping Installer.Told) {
        self.file = file
        self.told = told
    }
    func run(_ url: URL) async throws {
        got = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        if got > 0 { request.setValue("bytes=\(got)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { c in
            over = c
            session.dataTask(with: request).resume()
        }
    }
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            switch code {
            case 200, 206:
                // 200 means that it starts from the beginning again.
                if code == 200 || !FileManager.default.fileExists(atPath: file.path) {
                    got = 0
                    guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
                let h = try FileHandle(forWritingTo: file)
                try h.seekToEnd()
                handle = h
                all = got + max(0, response.expectedContentLength)
                completionHandler(.allow)
            case 416:
                // Nothing is left to load. The checksum decides whether it is right.
                complete = true
                completionHandler(.cancel)
            default: throw Installer.Trouble.refused(code)
            }
        } catch {
            trouble = error
            completionHandler(.cancel)
        }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch {
            trouble = error
            dataTask.cancel()
            return
        }
        got += Int64(data.count)
        let part = all > 0 ? min(1, Double(got) / Double(all)) : nil
        let text = part.map { "\(Int($0 * 100))%" } ?? "\(got / 1_000_000) MB"
        if text != shown {
            shown = text
            told(text, part)
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        if let trouble {
            over?.resume(throwing: trouble)
        } else if let error, !complete {
            over?.resume(throwing: error)
        } else {
            over?.resume()
        }
        over = nil
    }
}
