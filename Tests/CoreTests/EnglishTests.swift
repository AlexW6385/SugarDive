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
@MainActor @Test func chineseThatMakesSenseWins() async {
    #expect(await hear(["点分享"], English("open Safari", surer: true)).1 == ["press 8"])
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
