import Testing

@testable import Core

/// What the Chinese and the English recognizer make of the same sound. The transcripts are made up.
@MainActor private func hear(_ chinese: [String], _ english: English) async -> (Flow, [String]) {
    let desk = FakeDesk(world())
    let flow = Flow(desk)
    flow.warm()
    for _ in 0..<5 { await Task.yield() }
    flow.hearingEnglish(english)
    flow.finish(chinese)
    for _ in 0..<4 {
        await flow.job?.value
        await Task.yield()
    }
    return (flow, desk.done)
}
@MainActor @Test func wholeEnglishRequests() async {
    #expect(await hear(["欧喷萨法瑞"], English("open Safari")).1.last?.hasPrefix("open Safari") == true)
    #expect(await hear(["死克肉当"], English("scroll down")).1.last?.hasPrefix("scroll 0 1") == true)
}
@MainActor @Test func englishNamesInChinese() async {
    #expect(await hear(["打开撒发蕊"], English("dark eye Safari")).1.last?.hasPrefix("open Safari") == true)
}
@MainActor @Test func theSurerLanguageGoesFirst() async {
    // From a real trial. Neither means anything exact on this screen.
    for (chinese, english) in [
        ("那老安命来witch part is deciding", "No no no I mean like which part is deciding"),
        ("嗯like witch witch Paul of you decide", "Like which part of you decides"),
    ] {
        #expect(English(english, surer: true).joining([chinese], names: []).first == english)
        #expect(English(english).joining([chinese], names: []) == [chinese])
    }
    #expect(English("because", surer: true).joining(["必考"], names: []) == ["必考"])
}
@MainActor @Test func chineseThatMakesSenseWins() async {
    #expect(await hear(["点分享"], English("open Safari")).1 == ["press 8"])
    #expect(await hear(["往下翻半页"], English("one shot from Banyan")).1.last == "scroll 0 1 50")
}
@Test func onlyRequestsCount() {
    for text in ["open Safari", "please click share", "scroll down", "undo", "can you find the video about black holes"] {
        #expect(English(text).request, "\(text)")
    }
    for text in ["", "how shall", "show you shot", "dark eye", "ni how", "no", "knee"] {
        #expect(!English(text).request, "\(text)")
    }
    #expect(English("what is this page about", surer: true).request)
}
@Test func namesAreOnlyTakenWhenNothingGetsLost() {
    let names = ["Notion", "Visual Studio Code", "Code", "Safari"]
    #expect(English("dark eye notion").mixed(["打开诺神"], names: names) == ["打开Notion"])
    #expect(English("die visual studio code").mixed(["打开微秀"], names: names) == ["打开Visual Studio Code"])
    #expect(English("dan your bend the notion").mixed(["点右边的诺神"], names: names) == [])
    #expect(English("notion safari").mixed(["打开诺神"], names: names) == [])
    #expect(English("dark eye motion").mixed(["打开诺神"], names: names) == [])
}
@Test func theModelGetsBoth() {
    let e = English("No I mean which part is deciding", surer: true, score: 0.98, chinese: 0.23)
    let words = e.both("那老安命来witch part is deciding") ?? ""
    #expect(words.contains("那老安命来witch part is deciding") && words.contains("No I mean which part is deciding"))
    // With Chinese the English recognizer hears next to nothing, and the same words twice help nobody.
    #expect(English("No", score: 0.02, chinese: 0.95).both("能听到吗") == nil)
    #expect(English("open Safari", score: 0.9, chinese: 0.8).both("open safari") == nil)
}
@MainActor private final class Joiner: Mind {
    var asked = [String]()
    func look(_ s: Scene) {}
    func think(_ s: Scene, _ words: String) async throws -> String { "none" }
    func join(_ both: String, names: [String]) async throws -> String {
        asked.append(both)
        return "点分享"
    }
}
@MainActor @Test func bothBecomeOneSentence() async {
    let desk = FakeDesk(world())
    let flow = Flow(desk), mind = Joiner()
    flow.mind = mind
    var shown = [String]()
    flow.transcribed = { shown.append($0) }
    flow.warm()
    for _ in 0..<5 { await Task.yield() }
    flow.hearing(["点一下那个谢尔"])
    flow.hearingEnglish(English("then need a share", score: 0.4, chinese: 0.6))
    flow.finish()
    for _ in 0..<60 { await Task.yield() }
    await flow.job?.value
    #expect(mind.asked.count == 1)
    // What was heard is shown until the sentence is there.
    #expect(shown == ["点一下那个谢尔", "点分享"])
    #expect(desk.done == ["press 8"])
}
