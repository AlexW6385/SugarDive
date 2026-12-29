import AVFoundation
import Core
import Testing

@testable import Audio
@testable import Mac

@Test func namesComeFromTheAppsThemselves() async {
    let library = Library()
    await library.load()
    let names = await library.names(for: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
    #expect(names.others("Equals") == ["等于"])
    #expect(names.others("等于") == ["Equals"])
    for (en, zh) in [
        ("New Tab", "新建标签页"), ("Close Window", "关闭窗口"), ("Save…", "保存"), ("Move to Trash", "移到废纸篓"),
    ] {
        #expect(names.others(en).contains(zh), "\(en): \(names.others(en))")
    }
    let apps = await library.apps()
    let calculator = apps.first { $0.url.lastPathComponent == "Calculator.app" }
    #expect(Set(["计算器", "Calculator"]).isSubset(of: calculator?.names ?? []), "\(calculator?.names ?? [])")
    // It exists in two folders, but 打开 Safari must not ask which one.
    #expect(apps.filter { $0.names.contains("Safari") }.count == 1)
}
@Test func shortcutsAreReadFromMenus() {
    #expect(Desktop.chord("C", 0, nil) == Chord("c", .command))
    #expect(Desktop.chord("T", 1, nil) == Chord("t", [.command, .shift]))
    #expect(Desktop.chord("F", 4, nil) == Chord("f", [.command, .control]))
    #expect(Desktop.chord("⇥", 12, 48) == Chord("tab", .control))
    #expect(Desktop.chord(nil, 0, nil) == nil)
    for c in Command.all where !c.chord.key.isEmpty {
        #expect(Keys.codes[c.chord.key] != nil || Media.keys[c.chord.key] != nil, "\(c.names[0])")
    }
}

private let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
private func sound(_ level: Float, _ n: AVAudioFrameCount = 320) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
    b.frameLength = n
    for i in 0..<Int(n) { b.floatChannelData![0][i] = level * sin(Float(i) * 0.7) }
    return b
}
private final class Deaf: Hearer { func append(_ b: AVAudioPCMBuffer) {} }
@Test func speechOpensTheGateAndNoiseDoesNot() {
    // The hardware decides how long the pieces are: 20 ms, 32 ms or 5 ms here.
    for piece: AVAudioFrameCount in [320, 512, 80] {
        for (room, speech): (Float, Float) in [(0.0005, 0.02), (0.002, 0.03), (0.01, 0.08)] {
            let gate = VoiceGate()
            func play(_ level: Float, ms: Int) -> [VoiceGate.Event] {
                (0..<ms * 16 / Int(piece)).compactMap { _ in gate.take(sound(level, piece)) }
            }
            // One click, 20 ms long, in three seconds of an empty room.
            #expect((play(room, ms: 2000) + play(0.2, ms: 20) + play(room, ms: 1000)).isEmpty, "room \(room)")
            // Once, even though nobody has opened a request yet.
            #expect(play(speech, ms: 400) == [.onset], "room \(room)")
            gate.open(Deaf())
            #expect(Set(play(speech, ms: 400)) == [.loud])
            // 420 ms of silence end the part, and speaking again opens the next one.
            #expect(play(room, ms: 380).allSatisfy { $0 == .loud })
            #expect(play(room, ms: 120) == [.pause])
            #expect(gate.voiced)
            _ = gate.close()
            // Typing, 40 ms for a key, does not look like speech. Neither do three quick ones.
            for _ in 0..<15 { #expect((play(speech, ms: 40) + play(room, ms: 160)).isEmpty, "room \(room)") }
            for _ in 0..<3 { #expect((play(speech, ms: 20) + play(room, ms: 60)).isEmpty, "room \(room)") }
            _ = play(room, ms: 500)
            // Mixed into speech it does not count as such.
            #expect(play(speech, ms: 200) == [.onset])
            gate.open(Deaf())
            for _ in 0..<20 { _ = play(speech, ms: 20) + play(room, ms: 120) }
            #expect(!gate.voiced)
            _ = gate.close()
        }
    }
}
@Test func aSoftVoiceOpensTheGateToo() {
    let gate = VoiceGate()
    func play(_ level: Float, ms: Int) -> [VoiceGate.Event] {
        (0..<ms / 20).compactMap { _ in gate.take(sound(level)) }
    }
    // Barely above the room, but for half a second.
    #expect((play(0.0005, ms: 1000) + play(0.0026, ms: 200)).isEmpty)
    #expect(play(0.0026, ms: 300) == [.onset])
    _ = gate.close()
    #expect((play(0.0005, ms: 200) + play(0.0026, ms: 300)) == [.onset])
    gate.open(Deaf())
    // The end of the word is heard although the room is louder than silence.
    #expect(play(0.2, ms: 200).allSatisfy { $0 == .loud })
    #expect(play(0.009, ms: 440) == [.pause])
    #expect(gate.close().1 > 0.01)
}
@Test func piecesOfTheVocabularyAreReadFromTheModel() {
    // Two pieces, each with a text and a score, then a field that does not matter.
    let one: [UInt8] = [0x0A, 0x03, 0xE7, 0x9A, 0x84, 0x15, 0x00, 0x00, 0x80, 0xBF], two: [UInt8] = [0x0A, 0x01, 0x41, 0x18, 0x02]
    let list = Speech.pieces([0x0A, UInt8(one.count)] + one + [0x0A, UInt8(two.count)] + two + [0x12, 0x01, 0x00])
    #expect(list.map(\.text) == ["的", "A"] && list.map(\.score) == [-1, 0])
}

@Test func functionAndForwardDeleteKeysHavePhysicalCodes() {
    for key in ["forwarddelete"] + (1...12).map({ "f\($0)" }) {
        #expect(Keys.codes[key] != nil && Keys.function.contains(key))
    }
}
