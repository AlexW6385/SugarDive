import AVFoundation
import Foundation

// The pipes carry raw audio and transcripts only in memory.
final class Streaming {
    let process = Process(), input = Pipe(), output = Pipe()
    let queue = DispatchQueue(label: "SugarDive.speech.pipe"), capacity = DispatchSemaphore(value: 16)
    func start(rate: Double, pause: Int, vad: Bool, event: @escaping (VoiceEvent) -> Void) throws {
        let bundle = Bundle.main.bundleURL
        let root = bundle.deletingLastPathComponent().appendingPathComponent(".build")
        guard let script = Bundle.main.url(forResource: "recognize", withExtension: "py") else {
            throw CocoaError(.fileNoSuchFile)
        }
        process.executableURL = root.appendingPathComponent("speech/bin/python")
        process.arguments = [
            "-I", "-B", script.path, root.appendingPathComponent("asr").path, String(rate), String(pause),
            vad ? "vad" : "energy",
        ]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in DispatchQueue.main.async { event(.failure) } }
        try process.run()
        let reader = output.fileHandleForReading
        Task.detached {
            do {
                for try await line in reader.bytes.lines {
                    let text = String(line.dropFirst())
                    let result: VoiceEvent
                    switch line.first {
                    case "S": result = .onset
                    case "P": result = .partial(text)
                    case "F": result = .final(text)
                    default: continue
                    }
                    await MainActor.run { event(result) }
                }
            } catch { await MainActor.run { event(.failure) } }
        }
    }
    func push(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0], capacity.wait(timeout: .now()) == .success else {
            return
        }
        let data = Data(bytes: samples, count: Int(buffer.frameLength) * 4)
        queue.async { [self] in
            defer { capacity.signal() }
            if process.isRunning { try? input.fileHandleForWriting.write(contentsOf: data) }
        }
    }
    func stop() {
        if process.isRunning { process.terminate() }
        queue.async { [self] in try? input.fileHandleForWriting.close() }
    }
}
