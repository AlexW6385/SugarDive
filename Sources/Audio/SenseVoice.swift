import AVFoundation
import Core

/// The worker owns the model for a listening session. Only the serial queue touches the pipes.
final class SenseVoice: @unchecked Sendable {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SugarDive/sense")
    static var installed: Bool {
        ["worker.py", "venv/bin/python", "model.int8.onnx", "tokens.txt"].allSatisfy {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }
    private let process = Process(), input = Pipe(), output = Pipe()
    private let work = DispatchQueue(label: "SugarDive.SenseVoice", qos: .userInitiated)

    init() throws {
        process.executableURL = Self.folder.appendingPathComponent("venv/bin/python")
        process.arguments = ["-I", Self.folder.appendingPathComponent("worker.py").path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }
    deinit { stop() }

    func decode(_ buffers: [AVAudioPCMBuffer], reply: @escaping (String?) -> Void) {
        work.async { [self] in
            let text = try? recognize(buffers)
            DispatchQueue.main.async { reply(text) }
        }
    }

    private func recognize(_ buffers: [AVAudioPCMBuffer]) throws -> String {
        guard let rate = buffers.first?.format.sampleRate, process.isRunning else { throw Problem.unavailable }
        let frames = buffers.reduce(0) { $0 + Int($1.frameLength) }
        guard frames > 0, Double(frames) <= rate * 32 else { throw Problem.invalid }
        var packet = [UInt32(rate), UInt32(frames * 4)].withUnsafeBytes { Data($0) }
        for buffer in buffers {
            guard buffer.format.sampleRate == rate, let ptr = buffer.floatChannelData?[0] else { throw Problem.invalid }
            packet.append(Data(bytes: ptr, count: Int(buffer.frameLength) * 4))
        }
        let timeout = DispatchWorkItem { [weak self] in self?.stop() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        defer { timeout.cancel() }
        try input.fileHandleForWriting.write(contentsOf: packet)
        var result = Data()
        while result.count < 16384 {
            // Foundation can wait for the full requested count on a pipe. The worker stays open.
            let data = output.fileHandleForReading.availableData
            guard !data.isEmpty else {
                throw Problem.unavailable
            }
            result.append(data)
            if result.last == 10 { return String(decoding: result.dropLast(), as: UTF8.self) }
        }
        throw Problem.invalid
    }
}
