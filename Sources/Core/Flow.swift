import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

/// What the window did after an action.
public enum Echo: Equatable, Sendable {
    case changed, responded, silent
    /// It is the person's turn. Says why.
    case waiting(String)
}

/// Everything the flow needs from the Mac. Tests use a scripted one.
@MainActor public protocol Desk: AnyObject {
    /// The front window, its menus and the installed apps. `fresh` rules out a recent copy, `wide` adds
    /// the other windows of the app as places to drop something.
    func look(fresh: Bool, wide: Bool) async throws -> World
    /// The same plan as the screen shows it now. Throws when the target is gone, covered or different.
    func review(_ t: Ticket) async throws -> Plan
    func perform(_ t: Ticket, _ lock: Interlock) async throws
    func settle(_ t: Ticket) async -> Echo
    /// Adds text that is only visible as pixels. Nil when that is not allowed or finds nothing.
    func readText(_ w: World) async throws -> World?
    /// How the last read, check or action went, for tracing.
    var report: String { get async }
    var copiedLink: String? { get }
}
extension Desk {
    public var report: String { get async { "" } }
    public var copiedLink: String? { nil }
}

/// One conversation: from words to a plan, a confirmation, an action and the next step.
@MainActor public final class Flow {
    public private(set) var message = "", heard = ""
    public private(set) var ticket: Ticket?
    /// Numbered from 1 on screen, in reading order.
    public private(set) var choices = [Plan]()
    /// The likely target while the person is still speaking.
    public private(set) var draft: Plan?
    public var phase: Phase { gate.phase }
    /// Seconds since the current question was asked.
    // Only events observed by the executor belong in this list, never a draft or a model reply.
    public private(set) var recentActions = [String]()
    public private(set) var planningStatus = "正在读取界面"
    public private(set) var answering = false
    public var needsConfirmation: Bool {
        gate.phase == .preview && ticket != nil && running != ticket?.nonce
    }
    public var progressPrefix: String {
        if phase == .idle || goal != nil || (stepNumber == 0 && rest == nil && !more) { return "" }
        return "第\(stepNumber + 1)步 · "
    }
    public var activity: String {
        switch gate.phase {
        case .idle: return answering ? "回答" : "反馈"
        case .planning: return planningStatus
        case .preview: return needsConfirmation ? "等你确认" : "正在核对目标"
        case .asking: return "等你选择"
        case .executing: return "正在执行"
        case .verifying: return "正在检查结果"
        }
    }
    private func progressing(_ status: String) {
        planningStatus = status
        changed()
    }
    public var age: Double { now() - since }
    public var changed: () -> Void = {}
    /// The phrase is complete. The microphone should start a new one.
    public var transcribed: (String) -> Void = { _ in }
    public var recognizing: () -> Bool = { false }
    public var phraseEnded: () -> Void = {}
    /// The person asked to stop listening.
    public var sleep: () -> Void = {}
    /// Whether the last phrase was much softer than the request it seems to answer.
    public var faint: () -> Bool = { false }
    public private(set) var job: Task<Void, Never>?
    /// When the last request came in, was understood and was carried out. For measuring.
    public private(set) var received = 0.0, planned = 0.0, acted = 0.0
    let desk: Desk
    /// Understands what the plain commands do not cover. Without it only those work.
    public var mind: Mind?
    /// An answer that was asked for while the person was still speaking.
    private var ahead: (words: String, scene: Scene, answer: Task<String, Error>)?
    /// What was said and done lately, for the model.
    private var talk = Talk()
    /// The step the model asked for, in its own words, and whether it wants to see the screen again after it.
    private var chosen: String?, more = false
    private var openedApps = Set<String>()
    private var previousModelAction: String?
    private var repeatTabPID: Int32?
    private var fromLastTab = false
    private var tabSequenceInterrupted = false
    /// Words whose request was stopped because the person went on speaking.
    private var held: (words: String, at: Double)?
    /// More steps than this are a loop and not a request.
    private static let longest = 20
    private let lock = Interlock()
    private var gate = Gate()
    private var rest: String?, stepNumber = 0, queued: String?, retries = 0
    private var asked: Ask?, last: Plan?, lastPhrase = "", grid: (CGRect, Int)?
    private var world: World?, looking: Task<Void, Never>?, running: UUID?
    private var since = 0.0, lastVoice = 0.0, lastText = 0.0, complete = false, settled = false,
        others = [String]()
    public init(_ desk: Desk) { self.desk = desk }

    // MARK: Speech

    /// Sound above the background level. Used to notice the end of a phrase early.
    public func voice(at t: Double = now()) { lastVoice = t }
    /// The transcript so far, best version first. `settled` means that only new words can still change it.
    public func hearing(_ versions: [String], settled: Bool = false, at t: Double = now()) {
        self.settled = settled
        guard let text = versions.first else { return }
        if Reply.noise(text) {
            guard !heard.isEmpty else { return }
            (heard, others, draft) = ("", [], nil)
            changed()
            return
        }
        if goal != nil, gate.phase != .preview, heard.isEmpty, !answers(text) {
            pauseNavigation()
        }
        if text == heard {
            others = Array(versions.dropFirst())
            return
        }
        if heard.isEmpty {
            warm()
            if Reply.of(text) == .request, !Reader.stopTask(text) { interrupt(t) }
        }
        heard = text
        others = Array(versions.dropFirst())
        lastText = t
        // A stop does not wait for the end of the phrase.
        if ([.stop, .cancel].contains(Reply.of(text)) || Reader.stopTask(text)), gate.phase != .idle {
            finish(reason: "立即停止")
            return
        }
        predict()
        changed()
        if settled { tick(t) }
    }
    /// Somebody who goes on speaking wants something else, or has not finished. What is only being thought about is
    /// thrown away, but its words are kept. A step that is already on its way ends, and nothing follows it.
    private func interrupt(_ t: Double) {
        switch gate.phase {
        case .planning:
            let first = goal == nil && stepNumber == 0 ? said : ""
            talk.drop()
            trace("INTERRUPTED, somebody speaks again")
            cancel("")
            if !first.isEmpty { held = (first, t) }
        case .executing, .verifying:
            tabSequenceInterrupted = true
            (rest, more) = (nil, false)
        default: break
        }
    }
    /// The last steps, for the questions: what was asked and answered.
    private var context = TurnContext()
    public var diagnostic: (String) -> Void = { _ in }
    /// Set while tracing. Gets everything that was seen and decided, including the text on screen.
    public var detail: ((String) -> Void)?
    private var traced = ""
    private func trace(_ text: @autoclosure () -> String) { if let detail { detail(text()) } }
    /// The same screen is written down only once.
    private func traceScreen(_ w: World) {
        guard detail != nil else { return }
        let text = Trace.screen(w)
        trace(text == traced ? "SCREEN unchanged" : text)
        traced = text
    }
    private var proposedByModel = false
    private var goal: Goal?
    private var paused: Goal?
    private var said = ""
    private func scene(_ w: World, query: String? = nil) -> Scene {
        if let goal {
            return Scene(w, limit: w.snapshot.elements.count > 80 ? 110 : 70, past: Array(goal.history.suffix(5)), goal: goal.request)
        }
        let history = query.map { TurnContext.contextual($0) || $0.hasPrefix("再") || $0.hasPrefix("继续") } == true
            ? context.history(for: w.snapshot) : []
        return Scene(w, past: history, query: query)
    }
    /// What is on screen, for the speech recognizer. Knowing the names makes them much easier to hear.
    public private(set) var labels = [String](), apps = [String]()
    /// Reads the window ahead of time, so nothing has to wait for it when the phrase ends.
    public func warm() {
        guard looking == nil else { return }
        looking = Task {
            world = try? await desk.look(fresh: false, wide: false)
            looking = nil
            if let world {
                let names = world.snapshot.elements.filter { !$0.secure }.map(\.label).filter { (2...36).contains($0.count) }
                labels = Array(Set(names).sorted().prefix(70))
                // People say Chrome, not Google Chrome.
                let list = world.apps.elements
                var seen = Set<String>()
                apps = (list.filter { $0.state == "running" } + list.filter { $0.state != "running" }).flatMap
                {
                    $0.names.prefix(2).flatMap { [$0, $0.split(separator: " ").last.map(String.init) ?? $0] }
                }.filter { seen.insert(key($0)).inserted }
                if !world.snapshot.secret && goal == nil { mind?.look(scene(world)) }
            }
            if !heard.isEmpty {
                predict()
                changed()
            }
        }
    }
    private func predict() {
        draft = nil
        complete = false
        if answers(heard) {
            complete = true
            return
        }
        guard let world, Reader.typing(heard).isEmpty, Reader.search(heard).isEmpty else { return }
        let text = sensible([heard] + others, world)
        switch answer(text, world, guesses: false).0 {
        case .act(let p):
            if p.sure { draft = p }
            // 打开 is a command, but most likely the beginning of 打开 Chrome. In the same way 点收藏 may
            // still become 点收藏夹.
            let k = key(p.target?.place == .window ? p.target!.label : text)
            complete =
                p.sure && !Reader.bare(text)
                && (k.isEmpty
                    || !world.snapshot.elements.contains { key($0.label).hasPrefix(k) && key($0.label) != k })
        case .choose: complete = true
        case .blocked, .unknown, .say: break
        }
    }
    /// Called often while something is pending. Ends phrases and drops what has expired.
    public func tick(_ t: Double = now()) {
        if let goal, t >= goal.deadline { cancel("导航超时，尚未核实目标") }
        if !heard.isEmpty {
            let quiet = t - lastVoice
            let steady = t - lastText
            let typing = !Reader.typing(heard).isEmpty || !Reader.search(heard).isEmpty
            // An ASR segment or a successful prediction is not an end-of-turn signal.
            // Before the pause its last words are still missing.
            if settled, !complete, !Reader.question(heard) { think(ahead: heard) }
            let wait = Reader.searchPrefix(heard) ? 2.0 : typing || Reader.bare(heard) ? 1.35 : complete ? 0.85 : 1.1
            if quiet >= wait, steady >= 0.25 {
                if recognizing() {
                    if quiet >= 4 {
                        discardSpeech()
                        phraseEnded()
                        cancel("没能听完整句，请再说一次")
                    }
                } else if settled || steady >= 0.5 {
                    finish(reason: String(format: "停顿 %.2f 秒", quiet))
                }
            }
        }
        switch gate.phase {
        case .preview, .asking: if heard.isEmpty, t - since > 20 { cancel("等太久了，请再说一次") }
        // Whatever hangs in the system or in an app must not make this one deaf.
        case .planning: if t - since > 15 { giveUp() }
        case .executing: if t - since > 10 { giveUp() }
        // An app that is slow to start does not hold up the next phrase for long.
        case .verifying: if t - acted > Flow.patience, let next = queued { goOn(next) }
        case .idle: break
        }
    }
    private func think(ahead words: String) {
        guard let mind, let world, !world.snapshot.secret, !Reader.bare(words), held == nil,
            !Reply.noise(words), [.idle, .verifying].contains(gate.phase)
        else { return }
        let command = Reader.command(words)
        guard !Reader.openCopiedLink(command), !Reader.feedback(command), Reader.tabCount(command) == nil, Reader.volume(command) == nil,
              !Reader.quitFront(command), !Reader.question(command) else { return }
        let whole = talk.text(adding: command)
        guard ahead?.words != whole else { return }
        ahead?.answer.cancel()
        let scene = self.scene(world, query: words)
        trace("AHEAD the model is asked about「\(whole)」before the phrase is over")
        let answer = Task {
            try await ModelCall.$speculative.withValue(true) { try await mind.think(scene, whole) }
        }
        ahead = (whole, scene, answer)
    }
    public func discardSpeech() {
        held = nil
        heard = ""
        others = []
        draft = nil
        settled = false
        complete = false
        ahead?.answer.cancel()
        ahead = nil
        changed()
    }
    private struct Judged { let outcome: Outcome?, step: String, more: Bool }
    /// What the model makes of the words. `whole` is what it reads: the words with what came before them.
    private func decide(_ text: String, _ w: World, _ whole: String) async throws -> Judged {
        do {
            let result = try await interpret(text, w, whole)
            trace("JUDGED the model's answer → \(Trace.outcome(result.outcome))\(result.more ? "\n  and another look after it" : "")")
            return result
        } catch {
            trace("JUDGED no usable answer: \(error)")
            throw error
        }
    }
    private func interpret(_ text: String, _ w: World, _ whole: String) async throws -> Judged {
        guard let mind else { throw Problem.unavailable }
        // The page may have moved on a little since the question was asked, which does not matter as long as the
        // chosen thing is still there. That is checked before it is used.
        let current = self.scene(w, query: text)
        // In a later step the words are those of the whole request.
        let spoken = (whole == talk.text ? talk.request : text).lowercased().replacingOccurrences(of: "输入法", with: "")
        let early = ahead?.words == whole && ahead?.scene == current ? ahead : nil
        if early == nil { ahead?.answer.cancel() }
        ahead = nil
        var scene = current
        trace(Trace.offered(scene, w))
        trace(early == nil ? "MODEL asked now" : "MODEL uses the answer that was asked for ahead")
        let answer: String
        if let early {
            answer = try await early.answer.value
        } else {
            answer = try await mind.think(scene, whole)
        }
        var step = try Step(answer)
        // The model confuses these two more than any others, and the words tell them apart.
        if step.action == "type", !Reader.search(text).isEmpty || ["搜索", "搜一", "搜搜", "search for "].contains(where: spoken.contains),
            Reader.typing(text).isEmpty
        {
            step.action = "search"
            // Typing needed a return after it, searching does not.
            if Reply.steps(text).1 == nil { step.more = false }
        }
        let line = step.action + (answer.split(separator: "\n").first?.drop { $0 != " " } ?? "")
        func judged(_ outcome: Outcome?, more: Bool = false) -> Judged { Judged(outcome: outcome, step: line, more: more) }
        if step.action == "search", Reader.search(text).isEmpty, Reader.siteSearch(text) == nil,
           !["搜", "查", "找", "search", "look up", "find"].contains(where: spoken.contains) {
            return judged(.blocked("没有听到搜索指令，已停下"))
        }
        if step.action == "scroll",
           !["滑", "滚", "翻", "往下", "往上", "向下", "向上", "往左", "往右", "下面", "上面", "顶部", "底部", "最底", "下一页", "上一页", "scroll", "page up", "page down"].contains(where: spoken.contains) {
            return judged(.blocked("没听清滚动方向，已停下"))
        }
        if step.action == "say" { return judged(.say(Reader.checkedReply(step.text))) }
        if step.action == "slide", let spot = step.to, !step.unnamed.isEmpty,
            let slider = Finder(w).progressSlider {
            return judged(.act(Plan(Action(.slide, text: spot), slider)), more: step.more)
        }
        for what in step.unnamed {
            if step.action == "slide", let jump = Finder(w).seek(step.to ?? "") { return judged(jump, more: step.more) }
            guard let e = try await locate(String(what.dropFirst()), w) else {
                return judged(.say("没看到「\(what.dropFirst())」"))
            }
            scene.targets.append((what, e))
        }
        let outcome = Finder(w, last: last?.target).take(step, scene, text)
        // Closing something is never just the nearest guess.
        if case .act(let p) = outcome, p.closes || p.action.op == .quit || p.action.chord == Chord("q", .command),
            !["关", "叉", "退", "不要了", "close", "quit", "exit"].contains(where: spoken.contains)
        {
            return judged(.blocked("没有听到要关掉什么"))
        }
        return judged(outcome, more: step.more)
    }
    /// Something that the list does not name, but that is there under another name or as text in the picture.
    private func locate(_ what: String, _ w: World) async throws -> Element? {
        if case .act(let p) = answer(what, w, guesses: false).0, p.sure, let e = p.target, e.place == .window
        {
            return e
        }
        guard let seen = try await desk.readText(w), case .act(let p) = answer(what, seen, guesses: false).0,
            p.sure
        else { return nil }
        return p.target
    }
    private static let patience = 3.0
    private static let blind = "现在读不到这个窗口，请检查辅助功能权限"
    private func giveUp() {
        let next = queued
        cancel("等了太久没有反应，请再说一次")
        if let next { submit(next) }
    }
    private func goOn(_ next: String) {
        queued = nil
        reset(.idle)
        submit(next)
    }
    /// The phrase is over, by silence, by the recognizer or by letting go of the key.
    public func finish(_ final: [String]? = nil, reason: String = "") {
        if let final, let text = final.first, !text.isEmpty {
            heard = text
            others = Array(final.dropFirst())
        }
        guard !heard.isEmpty else { return }
        let versions = Transcript.alternatives([heard] + others, apps: apps)
        // Recognition is less sure than the screen. Take the first version that makes sense here.
        var text = Reader.openCopiedLink(heard) ? heard : (world.map { sensible(versions, $0) } ?? heard)
        trace("HEARD「\(text)」 of \(versions.count) versions: \(versions.joined(separator: " / "))")
        // They went on speaking before the first half was done, so both halves are one request.
        var whole = false
        if let first = held, now() - first.at < 20, Reply.of(text) == .request,
           !Reader.feedback(Reader.command(text)), !Reader.stopTask(text), !Reader.question(text) {
            text = Transcript.join([[first.words], [text]])[0]
            whole = true
        }
        held = nil
        heard = ""
        others = []
        settled = false
        draft = nil
        transcribed(text)
        phraseEnded()
        submit(text, spoken: true, versions: whole ? [text] : versions, reason: reason)
    }
    private func sensible(_ versions: [String], _ w: World) -> String {
        if let first = versions.first, Reader.question(first) || !Reader.search(first).isEmpty || Reader.searchPrefix(first) { return first }
        return Finder(w, last: last?.target).sensible(versions, follow: asked != nil) { text in
            self.fits(text, w)
        }
    }
    private func fits(_ text: String, _ w: World) -> Bool {
        if answers(text) || !Reader.typing(text).isEmpty { return true }
        switch answer(text, w, guesses: false).0 {
        case .act(let p): return p.sure
        case .choose: return true
        default: return false
        }
    }
    /// A short answer. A number only is one while there are numbers to choose from.
    private func answers(_ text: String) -> Bool {
        switch Reply.of(text) {
        case .request: return false
        case .number: return !choices.isEmpty
        default: return true
        }
    }

    // MARK: Requests

    /// `versions` are the other transcripts of the same phrase.
    public func submit(_ text: String, spoken: Bool = false, versions: [String] = [], reason: String = "") {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = spoken ? Reader.command(original) : original
        guard !text.isEmpty else { return }
        trace("==== REQUEST「\(text)」 as heard「\(original)」 while \(gate.phase) · \(reason)")
        if key(text).range(of: #"^(不是)?(买)?(刚才那步回撤|回撤刚才那一步.*|撤回刚才那一步.*)$"#, options: .regularExpression) != nil {
            cancel("已停下。要返回上一页、恢复标签页还是撤销编辑？")
            return
        }
        if Reader.feedback(text) {
            lastPhrase = ""
            repeatTabPID = nil
            cancel("已停下，请说下一步要做什么")
            return
        }
        if Reader.stopTask(text) { cancel("已停止当前任务"); return }
        if ["你在干嘛","你在做什么","你在干什么","你现在在做什么"].contains(key(text)) {
            if gate.phase == .idle {
                say(recentActions.last.map { "当前空闲。最近操作：" + $0 } ?? "当前没有在执行的任务")
            } else { changed() }
            return
        }
        if ["打开","点开","点击","双击"].contains(key(text)), spoken, choices.isEmpty {
            cancel("请说出要操作的目标")
            return
        }
        if ["退出","退出去","退出一下","关掉这个","退出这个"].contains(key(text)),
           gate.phase != .idle || paused != nil {
            cancel("已退出当前任务")
            return
        }
        if ["点错了","还是点错了","操作错了","弄错了","你点错了","搞错了"].contains(key(text)) {
            lastPhrase = ""
            cancel("已停下，请说明正确目标")
            return
        }
        if Reader.question(text) {
            repeatTabPID = nil
            cancel("")
            start(text)
            return
        }
        if key(text).hasPrefix("不是输入") || key(text).hasPrefix("不是让你输入") {
            cancel("已停止输入，请说明要做的操作")
            return
        }
        if Reader.searchPrefix(text) {
            cancel("还没听到关键词，请说「搜索」加上要找的内容")
            return
        }
        if paused != nil, ["等一下", "稍等", "暂停一下", "等等"].contains(key(text)) { return }
        if key(text) == "继续", var resume = paused {
            paused = nil
            resume.deadline = now() + 75
            goal = resume
            start(resume.request)
            return
        }
        if ["等一下", "稍等", "暂停一下", "等等"].contains(key(text)), goal != nil {
            pauseNavigation()
            return
        }
        if (Reply.negated(text) || key(text).hasPrefix("算了")) && (goal != nil || paused != nil) {
            cancel("已停止导航")
            return
        }
        switch Reply.of(text) {
        case .confirm where ticket != nil && !["确定", "确认", "confirm"].contains(where: key(text).hasPrefix):
            // 好 or 对 is too easily said to authorize a pending action.
            changed()
            return
        case .confirm where ticket != nil:
            // From somewhere else in the room, or from a video.
            if spoken, faint() { changed() } else { confirm() }
            return
        case .stop, .cancel:
            // The first stop ends what is going on, a second one ends listening.
            if gate.phase == .idle, paused == nil, Reply.of(text) == .stop {
                // 停一下 is then about a video or a clock.
                if mind != nil, !Reply.final(text) { break }
                sleep()
                say("已停止")
            } else {
                cancel("已取消")
            }
            return
        case .sleep:
            cancel("已停止听")
            sleep()
            return
        case .wrong:
            let had = ticket != nil || !choices.isEmpty
            cancel(had ? "那是哪一个？说位置或名字" : "请再说一次")
            return
        case .again(let n) where repeatTabPID != nil && n == 1 && now() - acted < 60:
            begin("新建标签页", spoken: false, versions: [], repeatIn: repeatTabPID)
            return
        case .again(let n) where !lastPhrase.isEmpty:
            previousModelAction = nil
            openedApps.removeAll()
            (goal, rest, more, stepNumber) = (nil, nil, false, 0)
            talk.begin(lastPhrase)
            start(lastPhrase, times: n)
            return
        case .numbers:
            number()
            return
        case .grid:
            divide()
            return
        case .number(let n) where !choices.isEmpty:
            choose(n - 1)
            return
        default: break
        }
        if gate.phase == .preview || gate.phase == .executing,
            let more = Reply.next(text) ?? (spoken ? slurred(versions) : nil)
        {
            rest = rest.map { "\($0)，然后\(more)" } ?? more
            since = now()
            if let t = ticket, gate.phase == .preview { ask(t.plan) }
            return
        }
        // Somebody talks while a question is open. It stays open, unless the words ask for something else.
        if spoken, mind != nil, gate.phase == .preview || gate.phase == .asking, let world,
            !clear(answer(text, world, guesses: false).0)
        {
            since = now()
            let epoch = gate.epoch
            Task {
                let step = try? await self.decide(text, world, self.talk.text(adding: text))
                guard epoch == self.gate.epoch else { return }
                if step?.outcome != nil {
                    self.begin(text, spoken: true, versions: versions)
                } else {
                    self.changed()
                }
            }
            return
        }
        if spoken, gate.phase == .preview || gate.phase == .asking, let world,
            case .unknown(let miss) = answer(text, world).0, !miss.verb,
            sounding(versions.isEmpty ? [text] : versions, world) == nil
        {
            since = now()
            changed()
            return
        }
        let opening = gate.phase == .verifying && last?.action.op == .open && now() - acted < Flow.patience
        if gate.phase == .executing || opening {
            // Never interrupt an action halfway with the next one, which may also be meant for the app
            // that is just coming up.
            queued = text
            return
        }
        if !choices.isEmpty, let world, let p = Finder(world, last: last?.target).pick(text, from: choices) {
            run(p, world)
            return
        }
        begin(text, spoken: spoken, versions: versions)
    }
    private func begin(_ text: String, spoken: Bool, versions: [String], repeatIn: Int32? = nil) {
        repeatTabPID = nil
        fromLastTab = false
        tabSequenceInterrupted = false
        previousModelAction = nil
        openedApps.removeAll()
        paused = nil
        goal = nil
        talk.begin(text)
        var (first, tail) = Reply.steps(text)
        // Steps that need no thought are done one after the other. Anything else is one request for the model, which
        // looks at the screen after every step.
        if mind != nil, tail != nil, !(world.map { clear(answer(first, $0, guesses: false).0) } ?? false) {
            (first, tail) = (text, nil)
        }
        if mind != nil, tail == nil, !Reader.openCopiedLink(first), Reader.siteSearch(first) == nil, Goal.matches(first) {
            goal = Goal(request: first)
            trace("ROUTE a goal: the model picks one step after the other")
            ahead?.answer.cancel()
            ahead = nil
        }
        (rest, more) = (tail, false)
        stepNumber = 0
        retries = 0
        start(first, spoken: spoken, versions: tail == nil && !versions.isEmpty ? versions : [first], repeatIn: repeatIn)
    }
    /// `again` is another look at the screen for the same request, which only the model can do.
    private func start(_ text: String, times: Int = 1, spoken: Bool = false, versions: [String] = [], again: Bool = false, repeatIn: Int32? = nil) {
        // The target on offer, so that 另一个 can leave it out.
        let offered = ticket?.plan
        received = now()
        reset(.planning)
        if let offered { last = offered }
        proposedByModel = false
        chosen = nil
        planningStatus = "正在读取界面"
        answering = false
        message = text
        said = talk.request.isEmpty ? text : talk.request
        changed()
        let epoch = gate.epoch
        let first = stepNumber == 0
        let looking = self.looking
        job = Task {
            do {
                await looking?.value
                let wide = Reader.read(text).contains {
                    if case .drag = $0 { return true } else { return false }
                }
                let explicitSearch = Reader.search(text).first
                let count = Reader.tabCount(text)
                let question = Reader.question(text)
                let review = Reader.openCopiedLink(text) || text.contains("全屏") || text.contains("标签") || count != nil || repeatIn != nil || TurnContext.contextual(text) || question || explicitSearch != nil
                var w = try await desk.look(fresh: !first || review, wide: wide)
                try check(epoch)
                for _ in 0..<12 where again && w.snapshot.loading {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    w = try await desk.look(fresh: true, wide: false)
                    try check(epoch)
                }
                let screen = w.snapshot
                context.observe(screen)
                trace("CONTEXT window=\(screen.window) full=\(screen.full) tabTopic=\(context.tabTopic) search=\(context.lastSearch ?? "-") actions=\(context.actions) dialogue=\(context.dialogue)")
                traceScreen(w)
                if again {
                    guard !screen.secret else { return cancel("密码输入中，已停下") }
                    trace("ROUTE the model: step \(stepNumber + 1) of the same request")
                    progressing("正在思考下一步")
                    guard let found = try await understood(text, w, epoch) else { return cancel("没有想出下一步，已停下") }
                    proposedByModel = true
                    present(found, world ?? w)
                    return
                }
                if Reader.openCopiedLink(text) {
                    guard !screen.secret else { return cancel("密码输入中，已停下") }
                    guard let link = desk.copiedLink, Plan.address(link) != nil else {
                        return cancel("剪贴板里没有可打开的网页链接")
                    }
                    trace("ROUTE open the URL on the clipboard")
                    var plan = Plan(Action(.web, text: link))
                    plan.currentTab = true
                    lastPhrase = text
                    return run(plan, w)
                }
                if !screen.secret, question {
                    _ = context.related(text, screen, question: true, trace: diagnostic)
                }
                if !screen.secret, goal == nil, !question {
                    let finder = Finder(w)
                    let k = key(text)
                    if let pid = repeatIn {
                        lastPhrase = text
                        guard screen.pid == pid else { return cancel("应用已切换，请重新说明要做什么") }
                        return run(Plan(Action(.key, chord: Chord("t", .command))), w)
                    }
                    let chrome = w.front?.names.contains { ["google chrome","chrome"].contains(key($0)) } == true
                    if ["打开屏幕镜像","屏幕镜像","开启屏幕镜像","打开呃镜像打开屏幕镜像"].contains(k) {
                        return cancel("请从菜单栏打开控制中心，选择「屏幕镜像」和目标设备")
                    }
                    if k.range(of: #"^(不是)?(我说|我是说)?(请|帮我)?把?(这个)?(google chrome|chrome|窗口|浏览器)?(整个)?(进入)?全屏(全屏)?(chrome)?$"#, options: .regularExpression) != nil,
                       chrome || k.contains("chrome") {
                        guard chrome else { return cancel("请先切到 Chrome 窗口") }
                        guard !screen.full else { return cancel("Chrome 已在全屏模式") }
                        return run(Plan(Action(.key, chord: Chord("f", [.command,.control]))), w)
                    }
                    if ["不是打开chrome","回到chrome","切回chrome","不是这个大标签页我说chrome你先回到chrome"].contains(k) {
                        if chrome { return cancel("已经在 Chrome") }
                        return present(finder.resolve("打开Chrome"), w)
                    }
                    if chrome || finder.onPage {
                        if ["去哔哩哔哩","去网页版哔哩哔哩","去b站"].contains(k) {
                            return run(Plan(Action(.web, text: "https://www.bilibili.com")), w)
                        }
                        if k.range(of: #"^(打开|去网址|进入网址|访问)[a-z0-9 ]+点[a-z ]{2,12}$"#, options: .regularExpression) != nil {
                            let host = k.filter { $0.isASCII && !$0.isWhitespace || $0 == "点" }.replacingOccurrences(of: "点", with: ".")
                            guard Plan.address(host) != nil else { return cancel("请再说一遍网址") }
                            proposedByModel = true
                            return run(Plan(Action(.web, text: host)), w)
                        }
                        if k == "标签页", context.tabTopic { return cancel("要新建、切换还是关闭标签页？") }
                        if ["对啊搜索召唤师","对搜索召唤师"].contains(k), let query = context.lastSearch,
                           let plan = finder.siteSearch(query) { return run(plan,w) }
                        if let (chord, n) = Reader.browserKey(text, context: context) {
                            guard (1...20).contains(n) else { return cancel("请说明要打开 1 到 20 个标签页") }
                            context.tabTopic = true
                            lastPhrase = text
                            return run(Plan(Action(.key, chord: chord, times: n)), w)
                        }
                        if k.contains("标签") { context.tabTopic = true }
                        if k.range(of: #"^(不是)?(我说)?(请|帮我)?搜(索)?(我)?(刚才|刚刚|之前|上次)(我)?(说|提到|搜过|搜索)?的?(那个)?(名字|名称|词|关键词)?(上下文里不是有吗)?$"#, options: .regularExpression) != nil {
                            guard let query = context.lastSearch else { return cancel("这个页面还没有搜索记录，请再说一次关键词") }
                            trace("ROUTE search reference → " + query)
                            guard let plan = finder.siteSearch(query) else { return cancel("没找到站内搜索框，保留了关键词「\(query)」") }
                            return run(plan,w)
                        }
                        if case .search(let query, let field)? = explicitSearch,
                           ["","网页","页面","这里","搜索框","搜索栏"].contains(field), !Reply.negated(text),
                           !query.isEmpty, !TurnContext.contextual(query) {
                            context.lastSearch = query
                            if k.hasPrefix("搜索"), !query.hasPrefix("一下"), let p = finder.siteSearch(query) {
                                return run(p,w)
                            }
                        }
                    }
                    if let percent = Reader.volume(text) {
                        lastPhrase = text
                        return run(Plan(Action(.volume, text: String(percent))), w)
                    }
                    if ["声音", "音量", "系统音量", "把音量", "把声音", "volume", "set volume"].contains(where: k.hasPrefix),
                       ["百分之", "%", "％", "percent"].contains(where: text.contains) {
                        return cancel("请说明 0 到 100 之间的整数音量百分比")
                    }
                    if Reader.quitFront(text) {
                        lastPhrase = ""
                        guard let app = w.front else { return cancel("没能确认当前应用") }
                        return run(Plan(Action(.quit), app), w)
                    }
                    if let count {
                        lastPhrase = ""
                        guard (1...20).contains(count), let tabs = screen.readableTabs, tabs.count >= count,
                              w.menu.elements.contains(where: { $0.chord == Chord("w", .command) && $0.enabled }) else {
                            return cancel("无法核实标签页数量或关闭方式，已停下")
                        }
                        fromLastTab = k.contains("最后") || k.contains("最右")
                        guard !fromLastTab || chrome else { return cancel("无法核实最右侧标签页") }
                        return closeTab(count, w)
                    }
                    if text.contains("输入一下说"), !Reader.typing(text).isEmpty {
                        lastPhrase = text
                        return present(finder.resolve(text), w)
                    }
                    if ["退出","退出去","退出一下","关掉这个","退出这个"].contains(k) {
                        if screen.elements.contains(where: { !$0.hidden && ["AXSheet","AXDialog","AXPopover"].contains($0.role) }) {
                            run(Plan(Action(.key, chord: Chord("escape"))), w)
                        } else if screen.full && k != "关掉这个" { present(finder.resolve("退出全屏"), w) }
                        else { cancel("要退出哪个界面？退出应用请说应用名") }
                        return
                    }
                    if let result = context.related(text, screen, question: false, trace: diagnostic) {
                        trace("ROUTE rules: a button that belongs to the thing that was named")
                        present(result, w)
                        return
                    }
                    if let result = context.arithmetic(text, screen) {
                        trace("ROUTE rules: sums on a calculator")
                        present(result, w)
                        return
                    }
                    // 帮我搜搜好吃的火锅 is not about 搜好吃的火锅, and 打字说好的 not about 说好的. Only the model can tell
                    // where the text begins. What the rules make of it stays the way out.
                    if spoken, mind != nil, Reader.freeText(text) {
                        progressing("正在思考下一步")
                        if let found = try await understood(text, w, epoch), case .act(let p) = found,
                            [.type, .web].contains(p.action.op)
                                // Going to a field first is fine for writing. Looking something up is one step.
                                || more && [.press, .focus].contains(p.action.op) && Reader.search(text).isEmpty
                        {
                            trace("ROUTE the model: it knows best what to write")
                            proposedByModel = true
                            present(found, world ?? w)
                            return
                        }
                        try check(epoch)
                        (more, chosen) = (false, nil)
                    }
                    if case .search(let query, let field)? = explicitSearch, finder.onPage,
                       ["","网页","页面","这里","搜索框","搜索栏"].contains(field), !Reply.negated(text) {
                        if let plan = finder.siteSearch(query) { run(plan,w) }
                        else { cancel("当前网页没有明确的站内搜索框，未向外搜索") }
                        return
                    }
                }
                if question {
                    guard !w.snapshot.secret else { cancel("当前有密码框，已暂停读屏"); return }
                    guard let mind else { cancel("本地问答模型不可用"); return }
                    trace("ROUTE a question: the model answers and does nothing")
                    progressing("正在组织回答")
                    do {
                        let screenQuestion = Reader.aboutScreen(text)
                        var input = w
                        if screenQuestion {
                            let supplemented = try? await desk.readText(w)
                            try check(epoch)
                            if let supplemented, !supplemented.snapshot.secret,
                               supplemented.snapshot.pid == screen.pid, supplemented.snapshot.window == screen.window {
                                input = supplemented
                            }
                        }
                        let scene = Scene(input, past: context.history(for: screen), query: text, question: true)
                        let ocrCount = input.snapshot.elements.filter { $0.role == "OCR" }.count
                        diagnostic("question elements=\(screen.elements.count) partial=\(screen.partial) ocr=\(ocrCount) selected=\(scene.targets.count) text=\(scene.targets.filter { $0.element.kind == .text }.count)")
                        trace(Trace.offered(scene, input))
                        let reply = try await mind.think(scene, text)
                        try check(epoch)
                        let step = try Step(reply)
                        guard step.action == "say" else { throw Problem.invalid }
                        let replyText = Reader.limitScreenClaim(text, reply: Reader.checkedReply(step.text))
                        context.remember(text, replyText)
                        talk.drop()
                        cancel(replyText)
                        answering = true
                        changed()
                    } catch {
                        if epoch == gate.epoch { cancel("这次没能回答，请换个说法再问") }
                    }
                    return
                }
                if let search = Reader.siteSearch(text), goal == nil {
                    trace("ROUTE rules: search on this site")
                    guard !w.snapshot.secret, let plan = Finder(w).siteSearch(search.query) else {
                        cancel("没有找到明确的站内搜索框，请先打开目标页面或点进搜索框")
                        return
                    }
                    guard Finder(w).matchesSite(search.scope) else {
                        cancel("当前页面与指定网站不匹配，请先切换到目标页面")
                        return
                    }
                    run(plan, w)
                    return
                }
                if goal != nil {
                    try await navigate(w, epoch)
                    return
                }
                var phrase = text
                var (outcome, ask) = answer(text, w, guesses: mind == nil)
                trace("RULES → \(Trace.outcome(outcome))")
                // A page that still comes in may lack what was asked for, such as its search field.
                let start = now()
                var grew = start
                while w.snapshot.loading && !clear(outcome) && now() - start < 6
                    || searching(outcome) && now() - start < 6 && (w.snapshot.loading || now() - grew < 1)
                {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    let more = try await desk.look(fresh: true, wide: wide)
                    try check(epoch)
                    if more.snapshot.elements.count > w.snapshot.elements.count { grew = now() }
                    w = more
                    (outcome, ask) = answer(text, w, guesses: mind == nil)
                }
                if w.snapshot.secret {
                    guard case .act(let p) = outcome, p.target?.place == .app else {
                        cancel("有密码框在等输入，现在只能打开和切换应用")
                        return
                    }
                }
                trace(clear(outcome) ? "ROUTE rules: every word is explained" : "ROUTE the model: the rules are not sure")
                if mind != nil, !clear(outcome), let tab = Finder(w).behind(text) {
                    // It is shown before it goes.
                    rest = "关闭标签页"
                    return present(.act(tab), w)
                }
                if mind != nil, !clear(outcome) { progressing("正在思考下一步") }
                if mind != nil, !clear(outcome), let found = try await understood(text, w, epoch) {
                    proposedByModel = true
                    present(found, world ?? w)
                    return
                }
                if mind != nil { (outcome, ask) = answer(text, w) }
                if guessing(outcome), let (head, tail) = joint(text, w) {
                    rest = rest.map { "\(tail)，然后\($0)" } ?? tail
                    phrase = head
                    (outcome, ask) = answer(head, w)
                }
                // Other people talk too. Only words that sound like a request are worth more effort.
                if spoken, case .unknown(let miss) = outcome, !miss.request, sounding(versions, w) == nil {
                    cancel("没听懂「\(text.prefix(20))」")
                    return
                }
                // A cached copy can miss it, and so can a window that is still changing after the last step.
                let deadline = max(now() + (first ? 0 : 3), acted + 1.2)
                while retry(outcome) {
                    w = try await desk.look(fresh: true, wide: wide)
                    try check(epoch)
                    (outcome, ask) = answer(text, w)
                    if spoken, outcome.missed, let near = sounding(versions, w) {
                        (phrase, outcome, ask) = near
                        break
                    }
                    guard retry(outcome), now() < deadline else { break }
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
                // 切换到 can only mean an app, so the pixels of the window do not help.
                if case .unknown = outcome, let open = Finder(w).others(for: spoken ? versions : [text]) {
                    (world, lastPhrase) = (w, text)
                    present(open.count == 1 ? .act(open[0]) : .choose(open), w)
                    if !choices.isEmpty { say("没听清是哪个应用，说编号，或再说一次") }
                    return
                }
                // Some apps draw their text themselves. An exact match there beats a guess.
                if phrase == text, guessing(outcome), !Reply.negated(text),
                    let seen = try await desk.readText(w)
                {
                    try check(epoch)
                    let (o, a) = answer(text, seen)
                    if !retry(o) || (outcome.missed && !o.missed) { (outcome, ask, w) = (o, a, seen) }
                }
                try check(epoch)
                if spoken, let other = rival(outcome, text, versions, w) { outcome = other }
                world = w
                asked = ask ?? asked
                lastPhrase = phrase
                if times > 1, case .act(var p) = outcome, [.press, .key, .scroll].contains(p.action.op) {
                    p.action.times = min(20, p.action.times * times)
                    outcome = .act(p)
                }
                present(outcome, w)
            } catch let p as Problem {
                if epoch == gate.epoch { cancel(p == .denied ? Flow.blind : "窗口刚刚变了，请再说一次") }
            } catch { if !Task.isCancelled { cancel("操作中断，未能核实结果") } }
        }
    }
    private func completeNavigation(_ title: String) {
        if goal != nil {
            talk.did("找到「\(title.prefix(24))」")
        }
        cancel("当前页面「" + String(title.prefix(60)) + "」✓")
    }

    private func pauseNavigation() {
        let saved = goal
        cancel("已暂停，说「继续」重新观察")
        paused = saved
    }

    private func navigate(_ initial: World, _ epoch: Int) async throws {
        guard let mind, let task = goal else { return }
        var w = initial
        for _ in 0..<16 where w.snapshot.loading {
            try await Task.sleep(nanoseconds: 200_000_000)
            w = try await desk.look(fresh: true, wide: false)
            try check(epoch)
        }
        guard !w.snapshot.secret, !w.snapshot.loading else { return cancel("暂时无法安全读取页面") }
        world = w
        if task.reached(w.snapshot) { return completeNavigation(w.snapshot.title) }
        let view = scene(w)
        traceScreen(w)
        trace(Trace.offered(view, w))
        trace("GOAL「\(task.request)」 steps=\(task.steps) failures=\(task.failures) history: \(task.history.joined(separator: " ; "))")
        progressing("正在规划下一步")
        say("第\(task.steps + 1)步 · \(task.request.prefix(42))")
        let answer: String
        do {
            if let action = goal?.recovery(in: view) { answer = action }
            else if Goal.loadFailed(w.snapshot) {
                // A stale error banner can survive a successful reload. Only a uniquely requested
                // destination may be used while the error is visible. Never click retry twice.
                guard let exact = task.destinationAfterFailure(view) else {
                    return cancel("页面加载失败，未核实目标")
                }
                answer = "click " + exact
            }
            else { answer = try await mind.think(view, "最终目标：" + task.request) }
        }
        catch {
            try check(epoch)
            return cancel("本地模型未能给出下一步，已停下")
        }
        try check(epoch)
        trace("GOAL next step: \(answer)")
        guard now() < task.deadline, let step = try? Step(answer) else {
            return cancel("没有可靠的下一步，已停下")
        }
        if step.action == "ask" { return cancel("请补充：" + step.text) }
        if step.action == "done" {
            guard let proof = task.evidence(w.snapshot, quote: step.text) else {
                return cancel("未能核实目标，请说明要打开哪一项")
            }
            return completeNavigation(proof)
        }
        guard ["click", "scroll", "search", "open", "go"].contains(step.action),
              let result = Finder(w).take(step, view, task.request), case .act(let plan) = result,
              !plan.closes, plan.target?.secure != true else {
            return cancel("无法确定安全的下一步，请说出目标名称")
        }
        guard goal?.admit(plan, in: w.snapshot) == true else {
            return cancel("没有新进展或已达到步数上限，尚未核实目标")
        }
        lastPhrase = task.request
        run(plan, w)
    }

    /// Without a search field in sight the words go to a search engine.
    private func searching(_ o: Outcome) -> Bool {
        if case .act(let p) = o { return p.action.op == .web && Plan.address(p.action.text!) == nil }
        return false
    }
    /// Nothing is left to interpret: every word is explained, or it says why it cannot be done.
    private func clear(_ o: Outcome) -> Bool {
        switch o {
        case .act(let p): return p.sure
        case .choose(let list): return list.allSatisfy(\.sure)
        case .say: return true
        case .blocked, .unknown: return false
        }
    }
    /// Asks the model, once more on a fresh copy when the first one had nothing that fits. Nil when there is no
    /// model to ask, so that the plain ways can go on.
    private func understood(_ text: String, _ first: World, _ epoch: Int) async throws -> Outcome? {
        var w = first
        var kept: Outcome?
        for again in [false, true] {
            if again {
                w = try await desk.look(fresh: true, wide: false)
                trace("RETRY on a fresh copy of the screen")
                traceScreen(w)
            }
            guard let judged = try? await decide(text, w, talk.text) else {
                try check(epoch)
                return kept
            }
            try check(epoch)
            world = w
            guard let outcome = judged.outcome else {
                // Nothing is left to do.
                if stepNumber > 0 { return .say((last?.words ?? "") + " ✓") }
                return .unknown(Miss(phrase: text, name: text, verb: false))
            }
            // One more try, which knows what went wrong with the first one.
            kept = outcome
            switch outcome {
            case .blocked(let why) where !again:
                talk.failed(judged.step, String(why.prefix(16)))
                continue
            case .say where !again && judged.step.contains(" ?") && !judged.step.hasPrefix("say"):
                talk.failed(judged.step, "没找到")
                continue
            // It was answered, so the words are done with.
            case .say: talk.drop()
            default: break
            }
            // An app that has just come up may not show its search field yet.
            if searching(outcome), !again {
                try await Task.sleep(nanoseconds: 700_000_000)
                continue
            }
            chosen = judged.step
            more = judged.more
            // It knows about everything that was said, so nothing is left over for later.
            rest = nil
            lastPhrase = text
            if case .act(let p) = outcome, let e = p.target, e.place == .window, !e.label.isEmpty {
                // So that 左边那个 or 另一个 can go on from here.
                var want = Want()
                want.name = key(e.label)
                asked = .point(.press, want, times: 1)
            }
            return outcome
        }
        return nil
    }
    /// The first step and the others, when the phrase as a whole means nothing and nothing separates them.
    private func joint(_ text: String, _ w: World) -> (String, String)? {
        Reply.joints(text).first { step in
            if case .act(let p) = answer(step.first, w, guesses: false).0 {
                return p.sure
            } else {
                return false
            }
        }
    }
    /// 切换到Calculator and 切换到Chrome for the same sound: when the recognizer cannot tell which app it was,
    /// the person can.
    private func rival(_ o: Outcome, _ text: String, _ versions: [String], _ w: World) -> Outcome? {
        guard case .act(let p) = o, p.action.op == .open else { return nil }
        var plans = [p]
        for v in versions where v != text {
            guard case .act(let q) = answer(v, w, guesses: false).0, q.sure, q.action.op == .open,
                !plans.contains(where: { $0.target?.id == q.target?.id })
            else { continue }
            plans.append(q)
        }
        return plans.count > 1 ? .choose(plans) : nil
    }
    /// 然后连左边的收藏 was 然后点左边的收藏.
    private func slurred(_ versions: [String]) -> String? {
        let steps = versions.compactMap(Reply.after)
        return steps.isEmpty ? nil : world.flatMap { sounding(steps, $0)?.0 }
    }
    /// What was probably said, going by the sound. Always a question.
    private func sounding(_ versions: [String], _ w: World) -> (String, Outcome, Ask?)? {
        let versions = versions.map { Reply.after($0) ?? $0 }
        var phrases = [Finder(w, last: last?.target).sounding(versions, follow: asked != nil)].compactMap {
            $0
        }
        // 打开come was the second guess of the recognizer, and it is closer to Chrome than the first.
        phrases += versions.dropFirst().prefix(5).filter { v in Words.openers.contains(where: v.hasPrefix) }
        for phrase in phrases {
            let (o, a) = answer(phrase, w)
            switch o {
            case .act, .choose: return (phrase, o.doubted, a)
            default: continue
            }
        }
        return nil
    }
    private func guessing(_ o: Outcome) -> Bool {
        if case .blocked = o { return false } else { return retry(o) }
    }
    /// Whether a better answer may exist, on a fresh copy of the window or in another reading.
    private func retry(_ o: Outcome) -> Bool {
        switch o {
        case .unknown, .blocked: return true
        case .say: return false
        case .act(let p): return !p.sure
        case .choose(let list): return !list.allSatisfy(\.sure)
        }
    }
    /// A phrase on its own, or as a follow-up to the last one.
    private func answer(_ text: String, _ w: World, guesses: Bool = true) -> (Outcome, Ask?) {
        let finder = Finder(w, last: last?.target)
        // 左边的 alone is about what was just asked for, not about the leftmost thing on screen.
        if asked != nil, Finder.elliptic(text) {
            let (o, a) = finder.follow(text, asked, guesses: guesses)
            if a != nil { return (o, a) }
        }
        if let position = finder.positionRequest(text) { return (position, nil) }
        let (whole, ask) = finder.answer(text, guesses: guesses)
        if asked == nil, Finder.elliptic(text) {
            if case .act(let p) = whole, p.sure, p.target?.place == .window { return (whole, ask) }
            return (.blocked("说一下要点什么，例如「左边的收藏」"), nil)
        }
        if !retry(whole) { return (whole, ask) }
        if let (before, after) = Reply.correction(text) {
            let base = before.isEmpty ? asked : finder.answer(before, guesses: guesses).1 ?? asked
            let (o, a) = finder.follow(after, base, guesses: guesses)
            if a != nil { return (o, a) }
        }
        if Reply.negated(text) { return (.blocked("好，不动"), nil) }
        return (whole, ask)
    }
    private func present(_ outcome: Outcome, _ w: World) {
        since = now()
        if case .act = outcome {} else { trace("RESULT \(Trace.outcome(outcome))") }
        switch outcome {
        case .act(let p): run(p, w)
        case .choose(let list):
            choices = list.sorted { a, b in
                let (p, q) = (a.to ?? a.target, b.to ?? b.target)
                guard let p, let q else { return false }
                return abs(p.center.y - q.center.y) > 12 ? p.center.y < q.center.y : p.center.x < q.center.x
            }
            gate.revoke(.asking)
            lock.update(gate.epoch)
            let onScreen = list.contains { $0.target?.place == .window }
            say("有 \(list.count) 个，说编号\(onScreen ? "或位置" : "")，例如「第二个」\(onScreen ? "「左边的」" : "")")
        case .blocked(let why), .say(let why): cancel(why)
        case .unknown(let miss) where mind != nil && !miss.verb:
            cancel("没有听出要做什么：「\(miss.phrase.prefix(24))」")
        case .unknown(let miss):
            cancel(
                Reply.of(miss.phrase) == .confirm
                    ? "现在没有要确认的" : "没找到「\(miss.name)」。说「显示编号」可以按编号选")
        }
    }
    private func modelAction(_ plan: Plan, _ screen: Snapshot) -> String {
        "\(screen.window)|\(Goal.signature(screen))|\(plan.step)|\(String(describing: plan.target?.rect))"
    }

    private func closeTab(_ remaining: Int, _ w: World) {
        let select = fromLastTab && !w.snapshot.lastTabSelected
        var p = Plan(Action(.key, chord: Chord(select ? "9" : "w", .command)))
        p.tabsRemaining = remaining
        run(p, w)
    }

    private func run(_ p: Plan, _ w: World) {
        if p.closes || p.action.op == .quit || p.action.chord == Chord("q", .command) {
            guard p.action.times == 1 else { return cancel("无法核实关闭次数，请说明要关闭几个标签页") }
            more = false
        }
        if proposedByModel, stepNumber > 0, previousModelAction == modelAction(p, w.snapshot) {
            return cancel("界面和操作都没变，已停止重复执行")
        }
        if proposedByModel, p.action.op == .open, let app = p.target,
           openedApps.contains(app.label) {
            return cancel("已打开「\(app.label)」，没有继续重复打开")
        }
        do {
            if gate.phase != .planning { reset(.planning) }
            var s = w.snapshot
            s.time = now()
            let t = try gate.offer(p, s, gate.epoch)
            since = now()
            planned = since
            ticket = t
            choices = []
            let generated = proposedByModel || goal != nil
            trace("PLAN \(Trace.plan(p)), chosen by \(generated ? "the model" : "rules or the person")")
            if p.action.op == .web, Finder(w).onPage, Plan.address(p.action.text ?? "") == nil,
               !["全网","上网","浏览器","网页搜索","网上搜"].contains(where: said.contains) {
                return cancel("未找到明确的站内搜索目标，未向外搜索")
            }
            var confirm = p.requiresConfirmation(in: s)
            if generated {
                if w.front?.label.lowercased().contains("chrome") == true, said.contains("全屏"),
                   p.action.chord == Chord("f", [.shift,.command]) || p.action.chord == Chord("f", .command) {
                    return cancel("请说明要全屏显示浏览器窗口还是视频")
                }
                if p.conflicts(with: said) { return cancel("操作与原话不符，已停下") }
                if p.action.op == .web, let url = Plan.address(p.action.text ?? "") {
                    switch Plan.addressDecision(url, in: said) {
                    case .allow: break
                    case .ask: confirm = true
                    case .reject: return cancel("网址与原话不符，请说出完整网址")
                    }
                } else if [.type, .web].contains(p.action.op), !p.matchesContent(in: said) {
                    return cancel("无法从原话核实操作内容，请说出具体内容")
                }
            }
            if confirm { ask(p) } else { execute(t) }
        } catch { cancel("这个做不了") }
    }

    private func ask(_ p: Plan) {
        say("要\(p.words)吗？\(rest.map { "然后\($0)。" } ?? "")说「确定」就做")
    }

    // MARK: Confirmation and action

    public func confirm() {
        guard let t = ticket, gate.phase == .preview else { return }
        execute(t)
    }
    public func choose(_ i: Int) {
        guard choices.indices.contains(i), let world else {
            say("没有这个编号")
            return
        }
        let p = choices[i]
        if let (_, level) = grid, let e = p.target, level < 2 {
            divide(e.rect, level + 1)
            return
        }
        run(p, world)
    }
    private func execute(_ t: Ticket) {
        // Saying 确定 twice must not run it twice, nor call the first one a failure.
        guard running != t.nonce else { return }
        running = t.nonce
        since = now()
        let plan = t.plan
        message = plan.words
        changed()
        job = Task {
            do {
                let fresh = try await desk.review(t)
                if detail != nil {
                    let report = await desk.report
                    trace("CHECKED the target is still there. \(report)")
                }
                try gate.claim(t, fresh, allowed: true)
                changed()
                let begun = now()
                try await desk.perform(t, lock)
                trace("DONE「\(plan.words)」 in \(Int((now() - begun) * 1000)) ms")
                try check(t.epoch)
                acted = now()
                context.performed(plan.words)
                if plan.action.submit, let value = plan.action.text, plan.action.harmless, context.lastSearch != nil {
                    context.lastSearch = value
                }
                recentActions = Array(recentActions.suffix(7)) + [plan.words]
                gate.sent()
                ticket = nil
                last = plan
                previousModelAction = proposedByModel ? modelAction(plan, t.snapshot) : nil
                if plan.action.op == .open, let app = plan.target { openedApps.insert(app.label) }
                world = nil
                if goal == nil { talk.did(chosen ?? plan.step) }

                let opening = plan.action.op == .open
                say(opening ? "正在\(plan.words)…" : plan.words)
                if let next = queued, !opening {
                    goOn(next)
                    return
                }
                var echo = await desk.settle(t)
                trace("WINDOW \(echo) \(Int((now() - acted) * 1000)) ms after the action")
                try check(t.epoch)
                if case .waiting(let why) = echo { return cancel(why) }

                if echo != .silent, plan.action.times == 1,
                   (plan.action.chord ?? plan.target?.chord) == Chord("t", .command) {
                    repeatTabPID = t.snapshot.pid
                } else { repeatTabPID = nil }
                if let remaining = plan.tabsRemaining, queued == nil {
                    guard let before = t.snapshot.readableTabs else { return cancel("无法核实标签页数量") }
                    let selecting = plan.action.chord == Chord("9", .command)
                    let expected = before.count - (selecting ? 0 : 1)
                    var after = try await desk.look(fresh: true, wide: false)
                    for attempt in 0...3 {
                        try check(t.epoch)
                        let snap = after.snapshot
                        guard snap.pid == t.snapshot.pid, snap.window == t.snapshot.window, !tabSequenceInterrupted,
                              queued == nil else { return cancel("已停止关闭标签页") }
                        let n = snap.readableTabs?.count
                        trace("VERIFY tabs=\(n ?? -1) expected=\(expected) attempt=\(attempt)")
                        if n == expected && (!selecting || snap.lastTabSelected) { break }
                        guard attempt < 3, n == nil || n == before.count else {
                            return cancel(selecting ? "未核实已选中最后一个标签页" : "未核实标签页减少一个，已停止关闭")
                        }
                        try await Task.sleep(nanoseconds: 120_000_000)
                        after = try await desk.look(fresh: true, wide: false)
                    }
                    if selecting { return closeTab(remaining, after) }
                    echo = .changed
                    guard !tabSequenceInterrupted else { return cancel("已停止关闭标签页") }
                    if remaining > 1 {
                        stepNumber += 1
                        return closeTab(remaining - 1, after)
                    }
                }
                if goal == nil { talk.saw(plan.effect(echo)) }
                if echo == .silent, queued == nil, plan.action.op == .volume {
                    return cancel("未能核实系统音量，请检查输出设备")
                }
                if echo == .silent, queued == nil, more || rest != nil || goal != nil || !quiet(plan) {
                    return cancel(opening ? "\(plan.words)，但它一直没出现" : "\(plan.words)，但没看到窗口有反应")
                }
                if goal != nil, queued == nil {
                    let after = try await desk.look(fresh: true, wide: false)
                    try check(t.epoch)
                    guard !after.snapshot.secret else { return cancel("密码输入中，已停下") }
                    goal?.record(before: t.snapshot, after: after.snapshot, echo: echo)
                    if let task = goal {
                        stepNumber += 1
                        start(task.request)
                        return
                    }
                }
                if let desired = plan.seekSeconds, queued == nil {
                    let after = try await desk.look(fresh: true, wide: false)
                    try check(t.epoch)
                    guard !after.snapshot.secret, let playback = Finder(after).playing,
                          abs(playback.at - desired) <= 4 else {
                        return cancel("已尝试跳转，未能核实播放位置")
                    }
                }
                gate.revoke(.idle)
                lock.update(gate.epoch)
                if let next = queued {
                    goOn(next)
                    return
                }
                if more, rest == nil {
                    more = false
                    context.performed(plan, on: t.snapshot)
                    guard stepNumber + 1 < Flow.longest else { return cancel("做了 \(stepNumber + 1) 步还没做完，先停下") }
                    stepNumber += 1
                    start(talk.request, again: true)
                    return
                }
                if echo != .silent {
                    context.performed(plan, on: t.snapshot)
                }
                if rest == nil { warm() }
                if rest != nil, stepNumber >= 8 { return cancel("达到步数上限，仍有步骤未完成") }
                if let more = rest, stepNumber < 8 {
                    let (first, after) = Reply.steps(more)
                    rest = after
                    stepNumber += 1
                    start(first)
                } else if plan.tabsRemaining != nil {
                    say("已核实关闭指定的标签页 ✓")
                } else {
                    say(echo == .silent ? "\(plan.words)，未核实效果" : "\(plan.words) ✓")
                }
            } catch let p as Problem {
                if detail != nil {
                    let report = await desk.report
                    trace("FAILED \(p) at \(plan.words). \(report)")
                }
                guard t.epoch == gate.epoch else { return }
                queued = nil
                if plan.tabsRemaining != nil || plan.closes || plan.action.op == .quit || plan.action.chord == Chord("q", .command) {
                    return cancel("未核实关闭结果，已停止")
                }
                if plan.action.op == .volume { return cancel("当前输出设备无法设置或核实音量") }
                if p == .stale, gate.phase == .preview, !lastPhrase.isEmpty, retries < 2 {
                    // It moved between showing and doing. Find it again and ask again.
                    retries += 1
                    start(lastPhrase, again: stepNumber > 0 && rest == nil && goal == nil)
                } else if let step = chosen, goal == nil, p != .denied, retries < 1 {
                    // The model gets one more try, and is told what did not work.
                    retries += 1
                    talk.failed(step, "没有反应")
                    start(talk.request, again: true)
                } else {
                    cancel(
                        p == .denied
                            ? "目标被挡住了，或者正在输入密码"
                            : p == .unavailable ? "\(plan.words)：现在不可用" : "\(plan.words)没有成功")
                }
            } catch { if !Task.isCancelled { cancel("操作中断，未能核实结果") } }
        }
    }
    /// Actions that often change nothing visible in the window itself.
    private func quiet(_ p: Plan) -> Bool {
        !p.closes && [.hover, .key].contains(p.action.op)
    }
    private func check(_ epoch: Int) throws {
        guard epoch == gate.epoch, !Task.isCancelled else { throw CancellationError() }
    }

    // MARK: Numbers and grid

    private func number() {
        goal = nil
        rest = nil
        reset(.planning)
        let epoch = gate.epoch
        job = Task {
            let seen = try? await desk.look(fresh: true, wide: false)
            guard epoch == gate.epoch else { return }
            guard let w = seen else { return cancel(Flow.blind) }
            world = w
            let finder = Finder(w)
            let list = w.snapshot.elements.filter { $0.active && $0.enabled && !$0.secure && $0.path.isEmpty }
            present(list.isEmpty ? .blocked("这里没有可以编号的控件，试试「网格」") : .choose(finder.presses(list)), w)
            if !choices.isEmpty { say("说出编号就会点击") }
        }
    }
    private func divide(_ area: CGRect? = nil, _ level: Int = 0) {
        goal = nil
        rest = nil
        reset(.planning)
        let epoch = gate.epoch
        job = Task {
            let seen = try? await desk.look(fresh: false, wide: false)
            guard epoch == gate.epoch else { return }
            guard let w = seen else { return cancel(Flow.blind) }
            world = w
            let r = area ?? w.snapshot.bounds
            choices = (0..<9).map { i in
                let cell = CGRect(
                    x: r.minX + Double(i % 3) * r.width / 3, y: r.minY + Double(i / 3) * r.height / 3,
                    width: r.width / 3,
                    height: r.height / 3)
                return Plan(Action(.press), Element(90_000 + level * 9 + i, "grid", ["区域 \(i + 1)"], cell))
            }
            grid = (r, level)
            since = now()
            gate.revoke(.asking)
            lock.update(gate.epoch)
            say(level < 2 ? "说编号放大这一格" : "说编号点击这一格")
        }
    }

    // MARK: Ending

    public func cancel(_ note: String = "已取消") {
        if !note.isEmpty { trace("END " + note) }
        reset(.idle)
        goal = nil
        paused = nil
        ahead?.answer.cancel()
        ahead = nil
        (rest, more) = (nil, false)
        queued = nil
        say(note)
    }
    /// The person used the mouse or the keyboard. Their hands always win.
    public func touched() {
        switch gate.phase {
        case .preview, .asking: cancel("你在操作，已取消")
        // While it only thinks about a first step, a scroll or a click of the person is in nobody's way.
        case .planning where goal == nil && stepNumber == 0: break
        case .planning, .executing, .verifying: cancel("你在操作，已停下")
        default: break
        }
    }
    public func frontChanged() {
        context = TurnContext()
        world = nil
        if gate.phase == .preview || gate.phase == .asking { cancel("窗口换了，请再说一次") }
    }
    private func reset(_ phase: Phase) {
        since = now()
        answering = false
        planningStatus = "正在读取界面"
        gate.revoke(phase)
        lock.update(gate.epoch)
        job?.cancel()
        ticket = nil
        choices = []
        grid = nil
        draft = nil
    }
    public func say(_ text: String) {
        answering = false
        message = text
        changed()
    }
}
