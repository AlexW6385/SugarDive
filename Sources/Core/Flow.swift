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
    public private(set) var planningStatus = "Reading screen"
    public private(set) var answering = false
    public var needsConfirmation: Bool {
        gate.phase == .preview && ticket != nil && running != ticket?.nonce
    }
    public var progressPrefix: String {
        if phase == .idle || goal != nil || (stepNumber == 0 && rest == nil && !more) { return "" }
        return "Step \(stepNumber + 1) · "
    }
    public var activity: String {
        switch gate.phase {
        case .idle: return answering ? "Answer" : "Feedback"
        case .planning: return planningStatus
        case .preview: return needsConfirmation ? "Waiting for confirmation" : "Checking target"
        case .asking: return "Waiting for selection"
        case .executing: return "Running"
        case .verifying: return "Checking result"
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
    /// Production sessions always supply a model.
    public internal(set) var mind: Mind?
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
    private var speech = SpeechWindow()
    public var recentSpeech: String { speech.live }
    public func clearSpeechHistory() {
        speech = SpeechWindow()
        context = TurnContext()
    }
    /// More steps than this are a loop and not a request.
    private static let longest = 20
    private let lock = Interlock()
    private var gate = Gate()
    private var rest: String?, stepNumber = 0, queued: String?, retries = 0
    private var asked: Ask?, last: Plan?, lastPhrase = "", grid: (CGRect, Int)?
    private var world: World?, looking: Task<Void, Never>?, running: UUID?
    private var since = 0.0, lastText = 0.0, complete = false,
        others = [String]()
    public init(_ desk: Desk, mind: Mind) {
        self.desk = desk
        self.mind = mind
    }
    // The original model-free interpreter remains available to isolated Core tests.
    init(_ desk: Desk) { self.desk = desk }

    // MARK: Speech

    /// Flush buffered audio before committing a stable partial transcript.
    public var finalizeSpeech: () -> Void = {}
    /// The transcript so far, best version first. `settled` means that only new words can still change it.
    public func hearing(_ versions: [String], settled: Bool = false, at t: Double = now()) {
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
            if settled { tick(t) }
            return
        }
        if heard.isEmpty {
            warm()
            if Reply.of(text) == .request, !Reader.stopTask(text) { interrupt(t) }
        }
        if heard.isEmpty || key(text) != key(heard) { lastText = t }
        speech.update(text)
        heard = text
        others = Array(versions.dropFirst())
        // A stop does not wait for the end of the phrase.
        if ([.stop, .cancel].contains(Reply.of(text)) || Reader.stopTask(text)), gate.phase != .idle {
            finish(reason: "Stop")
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
            speech.remember(talk, result: "已打断")
            trace("INTERRUPTED " + talk.request)
            cancel("")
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
    private var seekBatches = 0
    private var proposedByModel = false
    private var goal: Goal?
    private var paused: Goal?
    private var said = ""
    private func history(_ s: Snapshot, current: Bool = true) -> [String] {
        guard !s.secret else { return [] }
        return speech.history(excluding: current ? speech.latest : nil) + context.searchHistory(for: s)
    }
    private func scene(_ w: World, query: String? = nil, current: Bool = true) -> Scene {
        let past = history(w.snapshot, current: current)
        if let goal {
            return Scene(w, limit: 40, past: past, goal: goal.request, progress: Array(goal.history.suffix(5)))
        }
        return Scene(w, limit: 26, past: past, query: query, progress: current ? talk.progress : [])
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
                if world.snapshot.secret { clearSpeechHistory() }
                else if goal == nil && gate.phase == .idle { mind?.look(scene(world, current: false)) }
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
        if let goal, t >= goal.deadline { cancel("Navigation timed out before reaching the destination") }
        if !heard.isEmpty {
            let steady = t - lastText
            let typing = !Reader.typing(heard).isEmpty || !Reader.search(heard).isEmpty
            // An ASR segment or a successful prediction is not an end-of-turn signal.
            // Before the pause its last words are still missing.
            let wait = Reader.searchPrefix(heard) ? 2.0 : typing || Reader.bare(heard) ? 1.35 : complete ? 0.85 : 1.1
            if steady >= wait {
                if recognizing() {
                    if steady >= 4 {
                        discardSpeech()
                        phraseEnded()
                        cancel("Couldn’t hear the full request. Try again.")
                    } else { finalizeSpeech() }
                } else {
                    finish(reason: String(format: "Pause %.2f s", steady))
                }
            }
        }
        switch gate.phase {
        case .preview, .asking: if heard.isEmpty, t - since > 20 { cancel("Timed out. Please repeat.") }
        // Whatever hangs in the system or in an app must not make this one deaf.
        case .planning: if t - since > 15 { giveUp() }
        case .executing: if t - since > 10 { giveUp() }
        // An app that is slow to start does not hold up the next phrase for long.
        case .verifying: if t - acted > Flow.patience, let next = queued { goOn(next) }
        case .idle: break
        }
    }
    public func discardSpeech() {
        speech.update("")
        heard = ""
        others = []
        draft = nil
        complete = false
        changed()
    }
    private struct Judged { let outcome: Outcome?, step: String, more: Bool }
    private func decide(_ text: String, _ w: World, current: Bool = true) async throws -> Judged {
        do {
            let result = try await interpret(text, w, current: current)
            trace("JUDGED the model's answer → \(Trace.outcome(result.outcome))\(result.more ? "\n  and another look after it" : "")")
            return result
        } catch {
            trace("JUDGED no usable answer: \(error)")
            throw error
        }
    }
    private func interpret(_ text: String, _ w: World, current: Bool = true) async throws -> Judged {
        guard let mind else { throw Problem.unavailable }
        var scene = self.scene(w, query: text, current: current)
        if current { talk.rejectedReply = false }
        trace(Trace.offered(scene, w))
        let answer = try await mind.think(scene, text)
        var step = try Step(answer, scene: scene)
        // A web field may expose its existing contents as its accessible name.
        // Do not let that name expand an explicit, shorter search term.
        if step.action == "search", case .search(let term, _)? = Reader.search(text).first,
           !term.isEmpty, step.text != term, step.text.contains(term),
           scene.inputFields.contains(where: { (step.field == nil || step.field == $0.name) && $0.element.names.contains(step.text) }) {
            step.text = term
        }
        let line = String(answer.split(separator: "\n").first ?? "")
        func judged(_ outcome: Outcome?, more: Bool = false) -> Judged { Judged(outcome: outcome, step: line, more: more) }
        if step.action == "search", Finder(w).playing != nil, Reader.search(text).isEmpty,
           text.range(of: #"(?i)搜|查|找|\b(search|find|look up|google)\b"#, options: .regularExpression) == nil,
           !TurnContext.contextual(text), !talk.performed {
            return judged(.say("Say “search” and the query to search during playback."))
        }
        if step.action == "clipboard" {
            guard step.text == "open", let link = desk.copiedLink, Plan.address(link) != nil else {
                return judged(.blocked("Couldn’t verify the clipboard link"))
            }
            var plan = Plan(Action(.web, text: link))
            plan.currentTab = true
            return judged(.act(plan), more: step.more)
        }
        if step.action == "search", step.field == nil, let plan = Finder(w).siteSearch(step.text) {
            return judged(.act(plan), more: step.more)
        }
        if step.action == "say" {
            let reply = Reader.checkedReply(step.text)
            if reply != step.text {
                // Never feed an invented success back as evidence, or redo a dispatched action.
                if talk.performed { return judged(.say("Action attempted. Check the result.")) }
                if Reader.question(text) { return judged(.say(reply)) }
                return Judged(outcome: .blocked(reply), step: "say", more: false)
            }
            return judged(.say(Reader.question(text) ? Reader.limitScreenClaim(text, reply: reply) : reply))
        }
        if step.action == "slide", let spot = step.to, !step.unnamed.isEmpty,
            let slider = Finder(w).progressSlider {
            return judged(.act(Plan(Action(.slide, text: spot), slider)), more: step.more)
        }
        for what in step.unnamed {
            if step.action == "slide", let jump = Finder(w).seek(step.to ?? "") { return judged(jump, more: step.more) }
            guard let e = try await locate(String(what.dropFirst()), w) else {
                return judged(.say("Couldn’t find 「\(what.dropFirst())」"))
            }
            scene.targets.append((what, e))
        }
        let outcome = Finder(w, last: last?.target).take(step, scene)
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
    private static let blind = "Can’t read this window. Check Accessibility access."
    private func giveUp() {
        let next = queued
        cancel("No response. Try again.")
        if let next { dispatch(next, queuedRequest: true) }
    }
    private func goOn(_ next: String) {
        queued = nil
        reset(.idle)
        dispatch(next, queuedRequest: true)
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
        let text = mind != nil || Reader.openCopiedLink(heard) ? heard : (world.map { sensible(versions, $0) } ?? heard)
        heard = ""
        others = []
        draft = nil
        transcribed(text)
        phraseEnded()
        submit(text, spoken: true, versions: versions, reason: reason)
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
        dispatch(text, spoken: spoken, versions: versions, reason: reason, queuedRequest: false)
    }
    private func dispatch(_ text: String, spoken: Bool = false, versions: [String] = [], reason: String = "", queuedRequest: Bool) {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = spoken ? Reader.command(original) : original
        guard !text.isEmpty else { return }
        if !queuedRequest {
            speech.commit(original)
            trace("\(reason.isEmpty ? "Input" : reason) · \(original)")
            trace("HISTORY " + speech.history().joined(separator: " ｜ "))
        }
        if mind == nil, ["你在干嘛","你在做什么","你在干什么","你现在在做什么"].contains(key(text)) {
            say(recentActions.last.map { "Idle. Last action · " + $0 } ?? "No task running")
            return
        }
        if Reader.stopTask(text) { cancel("Task stopped"); return }
        if ["退出","退出去","退出一下","关掉这个","退出这个"].contains(key(text)),
           gate.phase != .idle || paused != nil {
            cancel("Task ended")
            return
        }
        if mind == nil, Reader.question(text) {
            repeatTabPID = nil
            cancel("")
            stepNumber = 0
            talk.begin(text, id: speech.latest)
            start(text)
            return
        }
        if paused != nil, ["等一下", "稍等", "暂停一下", "等等", "pause navigation"].contains(key(text)) { return }
        if ["继续", "resume"].contains(key(text)), var resume = paused {
            paused = nil
            resume.deadline = now() + 75
            goal = resume
            start(resume.request)
            return
        }
        if ["等一下", "稍等", "暂停一下", "等等", "pause navigation"].contains(key(text)), goal != nil {
            pauseNavigation()
            return
        }
        if (Reply.negated(text) || key(text).hasPrefix("算了")) && (goal != nil || paused != nil) {
            cancel("Navigation stopped")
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
                say("Stopped")
            } else {
                cancel("Cancelled")
            }
            return
        case .sleep:
            cancel("Listening stopped")
            sleep()
            return
        case .wrong where mind == nil || ticket != nil || !choices.isEmpty:
            let had = ticket != nil || !choices.isEmpty
            cancel(had ? "Which one? Say its position or name." : "Please repeat")
            return
        case .again(let n) where mind == nil && repeatTabPID != nil && n == 1 && now() - acted < 60:
            begin("新建标签页", spoken: false, versions: [], repeatIn: repeatTabPID)
            return
        case .again(let n) where mind == nil && !lastPhrase.isEmpty:
            previousModelAction = nil
            openedApps.removeAll()
            (goal, rest, more, stepNumber) = (nil, nil, false, 0)
            talk.begin(lastPhrase, id: speech.latest)
            start(lastPhrase, times: n)
            return
        case .numbers:
            number()
            return
        case .grid:
            divide()
            return
        case .number where choices.isEmpty && key(text).contains("编号"):
            number()
            return
        case .number(let n) where !choices.isEmpty:
            choose(n - 1)
            return
        default: break
        }
        if mind == nil, gate.phase == .preview || gate.phase == .executing,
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
                let step = try? await self.decide(text, world, current: false)
                guard epoch == self.gate.epoch else { return }
                if step?.outcome != nil {
                    self.begin(text, spoken: true, versions: versions)
                } else {
                    self.changed()
                }
            }
            return
        }
        if mind == nil, spoken, gate.phase == .preview || gate.phase == .asking, let world,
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
        talk.begin(text, id: speech.latest)
        var (first, tail) = Reply.steps(text)
        if mind != nil { (first, tail) = (text, nil) }
        if mind != nil, tail == nil, !Reader.openCopiedLink(first), Reader.siteSearch(first) == nil, Goal.matches(first) {
            goal = Goal(request: first)
            trace("ROUTE a goal: the model picks one step after the other")
        }
        (rest, more) = (tail, false)
        stepNumber = 0
        retries = 0
        seekBatches = 0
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
        planningStatus = "Reading screen"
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
                let review = text.contains("进度") || text.contains("分钟") || text.contains("时长") || Reader.openCopiedLink(text) || text.contains("全屏") || text.contains("标签") || count != nil || repeatIn != nil || TurnContext.contextual(text) || question || explicitSearch != nil
                var w = try await desk.look(fresh: !first || review, wide: wide)
                try check(epoch)
                for _ in 0..<12 where again && w.snapshot.loading {
                    try await Task.sleep(nanoseconds: 250_000_000)
                    w = try await desk.look(fresh: true, wide: false)
                    try check(epoch)
                }
                let screen = w.snapshot
                if screen.secret { clearSpeechHistory() }
                context.observe(screen)
                trace("CONTEXT window=\(screen.window) full=\(screen.full) tabTopic=\(context.tabTopic) search=\(context.lastSearch ?? "-") history=\(history(screen))")
                traceScreen(w)
                guard mind != nil else {
                    return try await runWithoutModel(text, w, epoch, wide: wide, times: times,
                                                     spoken: spoken, versions: versions, repeatIn: repeatIn)
                }
                guard !screen.secret else { return cancel("Stopped for password entry") }
                if goal != nil { return try await navigate(w, epoch) }
                if !again {
                    let finder = Finder(w)
                    if key(text).range(of: #"^(请|你|帮我|给我|把)*(这个|当前的?)?(页面|网页|标签页)(关一下|关闭|关掉|关了)吧?$|^(请|帮我|给我)?(关掉|关闭)(这个|当前的?)?(页面|网页|标签页)吧?$|^close (this|the current) (page|tab)$"#, options: .regularExpression) != nil {
                        guard w.menu.elements.contains(where: { $0.enabled && $0.chord == Chord("w", .command) }),
                              w.snapshot.readableTabs != nil || ["chrome", "safari", "firefox", "microsoft edge", "brave", "arc"].contains(where: { w.front?.label.lowercased().contains($0) == true })
                        else { return cancel("Can’t identify a browser tab to close.") }
                        trace("ROUTE close current page")
                        return run(Plan(Action(.key, chord: Chord("w", .command))), w)
                    }
                    if let plan = Plan.currentPage(text) {
                        trace("ROUTE current tab")
                        proposedByModel = true
                        return present(.act(plan), w)
                    }
                    if key(text).range(of: #"^(没打开|没反应|没点开)(啊|呀)?(请|你)?(再)?(点开它|点它|点一次|试一次)$|^再点开它$|^try clicking it again$"#, options: .regularExpression) != nil,
                       last?.action.op == .press, let target = last?.target {
                        let matches = w.snapshot.elements.filter {
                            $0.role == target.role && !$0.hidden && $0.enabled && !$0.secure &&
                            !$0.label.isEmpty && $0.label == target.label
                        }
                        guard matches.count == 1 else { return cancel("Please name the target again.") }
                        return present(.act(Plan(Action(.press), matches[0])), w)
                    }
                    if let answer = finder.playbackAnswer(text) {
                        trace("ROUTE playback clock")
                        chosen = "say " + answer
                        return present(.say(answer), w)
                    }
                    if let position = finder.playbackRequest(text) {
                        trace("ROUTE playback position")
                        return present(position, w)
                    }
                }
                // A question can also be a request. Add evidence without narrowing the tool set.
                if question, Reader.aboutScreen(text) {
                    let supplemented = try? await desk.readText(w)
                    try check(epoch)
                    if let supplemented, !supplemented.snapshot.secret,
                       supplemented.snapshot.pid == screen.pid, supplemented.snapshot.window == screen.window {
                        w = supplemented
                    }
                }
                trace("ROUTE model")
                progressing("Choosing next step")
                guard let found = try await understood(text, w, epoch) else {
                    return cancel("No valid model instruction. No action taken.")
                }
                proposedByModel = true
                let current = world ?? w
                if case .act(let p) = found, p.action.chord == Chord("w", .command), let count {
                    guard count == p.action.times, (1...20).contains(count),
                          let tabs = current.snapshot.readableTabs, tabs.count >= count,
                          current.menu.elements.contains(where: { $0.chord == Chord("w", .command) && $0.enabled })
                    else { return cancel("Stopped. Couldn’t check the tab count or close command.") }
                    fromLastTab = text.contains("最后") || text.contains("最右")
                    guard !fromLastTab || current.front?.label.lowercased().contains("chrome") == true
                    else { return cancel("Couldn’t verify the last tab") }
                    return closeTab(count, current)
                }
                return present(found, current)
            } catch let p as Problem {
                if epoch == gate.epoch { cancel(p == .denied ? Flow.blind : "Window changed. Please repeat.") }
            } catch { if !Task.isCancelled { cancel("Interrupted before checking the result") } }
        }
    }
    private func completeNavigation(_ title: String) {
        if goal != nil {
            talk.did("找到「\(title.prefix(24))」")
        }
        cancel("Current page 「" + String(title.prefix(60)) + "」✓")
    }

    private func pauseNavigation() {
        let saved = goal
        cancel("Paused. Say “resume” to check again.")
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
        guard !w.snapshot.secret, !w.snapshot.loading else { return cancel("Can’t read this page safely yet") }
        world = w
        if task.reached(w.snapshot) { return completeNavigation(w.snapshot.title) }
        let view = scene(w)
        traceScreen(w)
        trace(Trace.offered(view, w))
        trace("GOAL「\(task.request)」 steps=\(task.steps) failures=\(task.failures) history: \(task.history.joined(separator: " ; "))")
        progressing("Planning next step")
        say("Step \(task.steps + 1) · \(task.request.prefix(42))")
        let answer: String
        do {
            answer = try await mind.think(view, "最终目标：" + task.request)
        }
        catch {
            try check(epoch)
            return cancel("Stopped. Model returned no next step.")
        }
        try check(epoch)
        trace("GOAL next step: \(answer)")
        guard now() < task.deadline, let step = try? Step(answer) else {
            return cancel("Stopped. No reliable next step.")
        }
        if step.action == "ask" { return cancel("Please clarify · " + step.text) }
        if step.action == "done" {
            guard let proof = task.evidence(w.snapshot, quote: step.text) else {
                return cancel("Which item should I open?")
            }
            return completeNavigation(proof)
        }
        guard ["click", "scroll", "search", "open", "go"].contains(step.action),
              let result = Finder(w).take(step, view), case .act(let plan) = result,
              !plan.closes, plan.target?.secure != true else {
            return cancel("Please name the next target")
        }
        guard goal?.admit(plan, in: w.snapshot) == true else {
            return cancel("Stopped without reaching the target. No progress or step limit reached.")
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
    /// Retry once with fresh targets. A failed inference never authorizes a rule-based action.
    private func understood(_ text: String, _ first: World, _ epoch: Int) async throws -> Outcome? {
        var w = first
        var kept: Outcome?
        for again in [false, true] {
            if again {
                w = try await desk.look(fresh: true, wide: false)
                try check(epoch)
                if w.snapshot.secret {
                    clearSpeechHistory()
                    return .blocked("Stopped for password entry")
                }
                trace("RETRY refreshed screen")
                traceScreen(w)
            }
            guard let judged = try? await decide(text, w) else {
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
                if judged.step == "say" { talk.rejectedReply = true }
                else { talk.failed(judged.step, String(why.prefix(16))) }
                continue
            case .say where !again && judged.step.contains(" ?") && !judged.step.hasPrefix("say"):
                talk.failed(judged.step, "没找到")
                continue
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
            return (.blocked("What should I click? Try “Favorites on the left”."), nil)
        }
        if !retry(whole) { return (whole, ask) }
        if let (before, after) = Reply.correction(text) {
            let base = before.isEmpty ? asked : finder.answer(before, guesses: guesses).1 ?? asked
            let (o, a) = finder.follow(after, base, guesses: guesses)
            if a != nil { return (o, a) }
        }
        if Reply.negated(text) { return (.blocked("No action taken"), nil) }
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
            say("\(list.count) choices. Say the number\(onScreen ? " or position" : "").")
        case .blocked(let why): cancel(why)
        case .say(let why):
            let reply = chosen?.hasPrefix("say ") == true
            end(why, reply: reply)
            if reply { answering = true; changed() }
        case .unknown(let miss) where mind != nil && !miss.verb:
            cancel("Unclear request · 「\(miss.phrase.prefix(24))」")
        case .unknown(let miss):
            cancel(
                Reply.of(miss.phrase) == .confirm
                    ? "Nothing to confirm" : "Couldn’t find 「\(miss.name)」. Say “show numbers”.")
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
        if proposedByModel, p.action.op == .quit || p.action.chord == Chord("q", .command),
           ["页面","网页","窗口","标签页"," page"," tab"," window"].contains(where: key(said).contains),
           !Reader.quitFront(said) {
            return cancel("Please specify the app to quit. No window or tab was closed.")
        }
        if p.closes || p.action.op == .quit || p.action.chord == Chord("q", .command) {
            guard p.action.times == 1 else { return cancel("How many tabs should I close?") }
            more = false
        }
        if proposedByModel, stepNumber > 0, p.action.chord == Chord("r", .command),
           last?.action.chord == p.action.chord {
            return cancel("Page already refreshed")
        }
        if proposedByModel, stepNumber > 0, previousModelAction == modelAction(p, w.snapshot) {
            return cancel("Stopped a repeated action on an unchanged screen")
        }
        if proposedByModel, p.action.op == .open, let app = p.target,
           openedApps.contains(app.label) {
            return cancel("「\(app.label)」 is already open")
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
            var confirm = p.requiresConfirmation(in: s)
            if generated {
                if p.currentTab && Reader.openCopiedLink(said) && p.action.text == desk.copiedLink {
                    // The URL came directly from the clipboard and was checked above.
                } else if p.action.op == .web, let url = Plan.address(p.action.text ?? "") {
                    switch Plan.addressDecision(url, in: said) {
                    case .allow: break
                    case .ask: confirm = true
                    case .reject: return cancel("Address mismatch. Say the full URL.")
                    }
                } else if [.type, .web].contains(p.action.op), !p.matchesContent(in: said),
                          !(p.action.submit && chosen?.hasPrefix("search ") == true && p.action.text.map { $0 == context.lastSearch || speech.containsSearch($0) } == true) {
                    return cancel("Please specify the exact text or value")
                }
            }
            if confirm { ask(p) } else { execute(t) }
        } catch { cancel("Action unavailable") }
    }

    private func ask(_ p: Plan) {
        speech.remember(talk, result: "等待确认 " + p.step)
        say("\(p.words)? \(rest.map { "Then \($0). " } ?? "")Say “confirm” to proceed.")
    }

    // MARK: Confirmation and action

    public func confirm() {
        guard let t = ticket, gate.phase == .preview else { return }
        execute(t)
    }
    public func choose(_ i: Int) {
        guard choices.indices.contains(i), let world else {
            say("Unknown number")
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
                if plan.action.submit, let value = plan.action.text, plan.action.harmless || chosen?.hasPrefix("search ") == true {
                    context.lastSearch = value
                }
                recentActions = Array(recentActions.suffix(7)) + [plan.words]
                gate.sent()
                ticket = nil
                last = plan
                previousModelAction = proposedByModel ? modelAction(plan, t.snapshot) : nil
                if plan.action.op == .open, let app = plan.target { openedApps.insert(app.label) }
                world = nil
                talk.did(plan.step)
                speech.remember(talk)

                let opening = plan.action.op == .open
                say(opening ? "\(plan.words)…" : plan.words)
                if let next = queued, !opening {
                    goOn(next)
                    return
                }
                var echo = await desk.settle(t)
                trace("OBSERVED \(Trace.observation(plan, echo)) · \(Int((now() - acted) * 1000)) ms")
                try check(t.epoch)
                if case .waiting(let why) = echo { return cancel(why) }

                if echo != .silent, plan.action.times == 1,
                   (plan.action.chord ?? plan.target?.chord) == Chord("t", .command) {
                    repeatTabPID = t.snapshot.pid
                } else { repeatTabPID = nil }
                if let remaining = plan.tabsRemaining, queued == nil {
                    guard let before = t.snapshot.readableTabs else { return cancel("Can’t verify tab count") }
                    let selecting = plan.action.chord == Chord("9", .command)
                    let expected = before.count - (selecting ? 0 : 1)
                    var after = try await desk.look(fresh: true, wide: false)
                    for attempt in 0...3 {
                        try check(t.epoch)
                        let snap = after.snapshot
                        guard snap.pid == t.snapshot.pid, snap.window == t.snapshot.window, !tabSequenceInterrupted,
                              queued == nil else { return cancel("Stopped closing tabs") }
                        let n = snap.readableTabs?.count
                        let count = n.map(String.init) ?? "unknown"
                        let selection = selecting ? (snap.lastTabSelected ? ", last tab selected" : ", last tab not selected") : ""
                        trace("OBSERVED Tabs \(count), expected \(expected)\(selection) (read \(attempt + 1))")
                        if n == expected && (!selecting || snap.lastTabSelected) { break }
                        guard attempt < 3, n == nil || n == before.count else {
                            return cancel(selecting ? "Can’t verify last tab selection" : "Stopped. Couldn’t confirm one tab closed.")
                        }
                        try await Task.sleep(nanoseconds: 120_000_000)
                        after = try await desk.look(fresh: true, wide: false)
                    }
                    if selecting { return closeTab(remaining, after) }
                    echo = .changed
                    guard !tabSequenceInterrupted else { return cancel("Stopped closing tabs") }
                    if remaining > 1 {
                        stepNumber += 1
                        return closeTab(remaining - 1, after)
                    }
                }
                talk.saw(plan.effect(echo))
                speech.remember(talk)
                trace("HISTORY " + speech.history().joined(separator: " ｜ "))
                if echo == .silent, queued == nil, plan.action.op == .brightness {
                    return cancel("Brightness did not reach the requested value")
                }
                if echo == .silent, queued == nil, plan.action.op == .volume {
                    return cancel("Can’t verify volume. Check the output device.")
                }
                if echo == .silent, queued == nil, more || rest != nil || goal != nil || !quiet(plan) {
                    return cancel(opening ? "\(plan.words) · App did not appear" : "\(plan.words) · No window response")
                }
                if goal != nil, queued == nil {
                    let after = try await desk.look(fresh: true, wide: false)
                    try check(t.epoch)
                    guard !after.snapshot.secret else { return cancel("Stopped for password entry") }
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
                    guard !after.snapshot.secret, after.snapshot.pid == t.snapshot.pid,
                          after.snapshot.window == t.snapshot.window,
                          let playback = Finder(after).playing else {
                        return cancel("Couldn’t verify playback position after seeking")
                    }
                    trace("OBSERVED Playback \(playback.at) / \(playback.total) s, target \(desired) s")
                    if abs(playback.at - desired) > 4 {
                        guard plan.action.times == 30, seekBatches < 7, let before = Finder(World(t.snapshot)).playing,
                              before.total == playback.total, after.snapshot.title == t.snapshot.title,
                              abs(playback.at - desired) + 10 < abs(before.at - desired),
                              (playback.at - desired) * (before.at - desired) > 0,
                              case .act(let next) = Finder(after).seek(String(format: "%d:%02d", Int(desired) / 60, Int(desired) % 60))
                        else { return cancel("Couldn’t verify playback position after seeking") }
                        seekBatches += 1
                        return run(next, after)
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
                    guard stepNumber + 1 < Flow.longest else { return cancel("Stopped after \(stepNumber + 1) steps") }
                    stepNumber += 1
                    start(talk.request, again: true)
                    return
                }
                if echo != .silent {
                    context.performed(plan, on: t.snapshot)
                }
                if rest == nil { warm() }
                if rest != nil, stepNumber >= 8 { return cancel("Step limit reached with steps remaining") }
                if let more = rest, stepNumber < 8 {
                    let (first, after) = Reply.steps(more)
                    rest = after
                    stepNumber += 1
                    start(first)
                } else if plan.tabsRemaining != nil {
                    say("Confirmed tab closure ✓")
                } else {
                    say("\(plan.words) ✓")
                }
            } catch let p as Problem {
                if detail != nil {
                    let report = await desk.report
                    trace("FAILED \(p) at \(plan.words). \(report)")
                }
                guard t.epoch == gate.epoch else { return }
                queued = nil
                if plan.tabsRemaining != nil || plan.closes || plan.action.op == .quit || plan.action.chord == Chord("q", .command) {
                    return cancel("Stopped. Couldn’t verify closure.")
                }
                if plan.action.op == .brightness { return cancel("Brightness unavailable on the main display") }
                if plan.action.op == .volume { return cancel("Can’t set or verify volume on this output") }
                if p == .stale, gate.phase == .preview, !lastPhrase.isEmpty, retries < 2 {
                    // It moved between showing and doing. Find it again and ask again.
                    retries += 1
                    trace("RETRY target changed")
                    start(lastPhrase, again: stepNumber > 0 && rest == nil && goal == nil)
                } else if let step = chosen, goal == nil, p != .denied, retries < 1 {
                    // The model gets one more try, and is told what did not work.
                    retries += 1
                    trace("RETRY action failed (\(p))")
                    talk.failed(step, "没有反应")
                    start(talk.request, again: true)
                } else {
                    cancel(
                        p == .denied
                            ? "Target covered or password entry active"
                            : p == .unavailable ? "\(plan.words) · Unavailable" : "\(plan.words) · Failed")
                }
            } catch { if !Task.isCancelled { cancel("Interrupted before checking the result") } }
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
            present(list.isEmpty ? .blocked("No controls to number. Try “show grid”.") : .choose(finder.presses(list)), w)
            if !choices.isEmpty { say("Say a number to click") }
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
                return Plan(Action(.press), Element(90_000 + level * 9 + i, "grid", ["Region \(i + 1)"], cell))
            }
            grid = (r, level)
            since = now()
            gate.revoke(.asking)
            lock.update(gate.epoch)
            say(level < 2 ? "Say a number to zoom in" : "Say a number to click")
        }
    }

    // MARK: Ending

    public func cancel(_ note: String = "Cancelled") { end(note, reply: false) }

    private func end(_ note: String, reply: Bool) {
        if !note.isEmpty {
            trace("END " + note)
            if [.planning, .preview, .verifying].contains(gate.phase) {
                speech.remember(talk, result: note, reply: reply)
                trace("HISTORY " + speech.history().joined(separator: " ｜ "))
            }
        }
        reset(.idle)
        goal = nil
        paused = nil
        (rest, more) = (nil, false)
        queued = nil
        say(note)
    }
    /// The person used the mouse or the keyboard. Their hands always win.
    public func touched() {
        switch gate.phase {
        case .preview, .asking: cancel("Cancelled when you took control")
        // While it only thinks about a first step, a scroll or a click of the person is in nobody's way.
        case .planning where goal == nil && stepNumber == 0: break
        case .planning, .executing, .verifying: cancel("Stopped when you took control")
        default: break
        }
    }
    public func frontChanged() {
        context = TurnContext()
        world = nil
        if gate.phase == .preview || gate.phase == .asking { cancel("Window changed. Please repeat.") }
    }
    private func reset(_ phase: Phase) {
        since = now()
        answering = false
        planningStatus = "Reading screen"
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

// MARK: Legacy interpreter for model-free Core fixtures

private extension Flow {
    func runWithoutModel(_ text: String, _ initial: World, _ epoch: Int, wide: Bool, times: Int,
                         spoken: Bool, versions: [String], repeatIn: Int32?) async throws {
        var w = initial
        let screen = w.snapshot
        let first = stepNumber == 0
        let explicitSearch = Reader.search(text).first
        let question = Reader.question(text)
        let count = Reader.tabCount(text)
        if Reader.openCopiedLink(text) {
            guard !screen.secret else { return cancel("Stopped for password entry") }
            guard let link = desk.copiedLink, Plan.address(link) != nil else {
                return cancel("No web link on the clipboard")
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
                guard screen.pid == pid else { return cancel("App changed. Repeat your request.") }
                return run(Plan(Action(.key, chord: Chord("t", .command))), w)
            }
            let chrome = w.front?.names.contains { ["google chrome","chrome"].contains(key($0)) } == true
            if ["打开屏幕镜像","屏幕镜像","开启屏幕镜像","打开呃镜像打开屏幕镜像"].contains(k) {
                return cancel("Open Control Center, select Screen Mirroring and choose a device.")
            }
            if k.range(of: #"^(不是)?(我说|我是说)?(请|帮我)?把?(这个)?(google chrome|chrome|窗口|浏览器)?(整个)?(进入)?全屏(全屏)?(chrome)?$"#, options: .regularExpression) != nil,
               chrome || k.contains("chrome") {
                guard chrome else { return cancel("Switch to Chrome first") }
                guard !screen.full else { return cancel("Chrome is already in full screen") }
                return run(Plan(Action(.key, chord: Chord("f", [.command,.control]))), w)
            }
            if ["不是打开chrome","回到chrome","切回chrome","不是这个大标签页我说chrome你先回到chrome"].contains(k) {
                if chrome { return cancel("Already in Chrome") }
                return present(finder.resolve("打开Chrome"), w)
            }
            if chrome || finder.onPage {
                if ["去哔哩哔哩","去网页版哔哩哔哩","去b站"].contains(k) {
                    return run(Plan(Action(.web, text: "https://www.bilibili.com")), w)
                }
                if k.range(of: #"^(打开|去网址|进入网址|访问)[a-z0-9 ]+点[a-z ]{2,12}$"#, options: .regularExpression) != nil {
                    let host = k.filter { $0.isASCII && !$0.isWhitespace || $0 == "点" }.replacingOccurrences(of: "点", with: ".")
                    guard Plan.address(host) != nil else { return cancel("Repeat the URL") }
                    proposedByModel = true
                    return run(Plan(Action(.web, text: host)), w)
                }
                if k == "标签页", context.tabTopic { return cancel("Create, switch or close tabs?") }
                if ["对啊搜索召唤师","对搜索召唤师"].contains(k), let query = context.lastSearch,
                   let plan = finder.siteSearch(query) { return run(plan,w) }
                if let (chord, n) = Reader.browserKey(text, context: context) {
                    guard (1...20).contains(n) else { return cancel("Choose 1 to 20 tabs to open") }
                    context.tabTopic = true
                    lastPhrase = text
                    return run(Plan(Action(.key, chord: chord, times: n)), w)
                }
                if k.contains("标签") { context.tabTopic = true }
                if k.range(of: #"^(不是)?(我说)?(请|帮我)?搜(索)?(我)?(刚才|刚刚|之前|上次)(我)?(说|提到|搜过|搜索)?的?(那个)?(名字|名称|词|关键词)?(上下文里不是有吗)?$"#, options: .regularExpression) != nil {
                    guard let query = context.lastSearch else { return cancel("Repeat the search terms") }
                    trace("ROUTE search reference → " + query)
                    guard let plan = finder.siteSearch(query) else { return cancel("No site search. Saved query · 「\(query)」") }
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
                return cancel("Choose a whole number from 0 to 100 for volume")
            }
            if Reader.quitFront(text) {
                lastPhrase = ""
                guard let app = w.front else { return cancel("Can’t identify the current app") }
                return run(Plan(Action(.quit), app), w)
            }
            if let count {
                lastPhrase = ""
                guard (1...20).contains(count), let tabs = screen.readableTabs, tabs.count >= count,
                      w.menu.elements.contains(where: { $0.chord == Chord("w", .command) && $0.enabled }) else {
                    return cancel("Stopped. Couldn’t check the tab count or close command.")
                }
                fromLastTab = k.contains("最后") || k.contains("最右")
                guard !fromLastTab || chrome else { return cancel("Couldn’t verify the last tab") }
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
                else { cancel("What should I close? To quit an app, say its name.") }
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
            if case .search(let query, let field)? = explicitSearch, finder.onPage,
               ["","网页","页面","这里","搜索框","搜索栏"].contains(field), !Reply.negated(text) {
                if let plan = finder.siteSearch(query) { run(plan,w) }
                else { cancel("No clear site search field. Skipped external search.") }
                return
            }
        }
        if let search = Reader.siteSearch(text), goal == nil {
            trace("ROUTE rules: search on this site")
            guard !w.snapshot.secret, let plan = Finder(w).siteSearch(search.query) else {
                cancel("No clear site search field. Open the page or focus the search field.")
                return
            }
            guard Finder(w).matchesSite(search.scope) else {
                cancel("Site mismatch. Open the requested site first.")
                return
            }
            run(plan, w)
            return
        }
        var phrase = text
        var (outcome, ask) = answer(text, w, guesses: true)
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
            (outcome, ask) = answer(text, w, guesses: true)
        }
        if w.snapshot.secret {
            guard case .act(let p) = outcome, p.target?.place == .app else {
                cancel("Password field active. Only app switching and launching are available.")
                return
            }
        }
        if guessing(outcome), let (head, tail) = joint(text, w) {
            rest = rest.map { "\(tail)，然后\($0)" } ?? tail
            phrase = head
            (outcome, ask) = answer(head, w)
        }
        // Other people talk too. Only words that sound like a request are worth more effort.
        if spoken, case .unknown(let miss) = outcome, !miss.request, sounding(versions, w) == nil {
            cancel("Couldn’t understand 「\(text.prefix(20))」")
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
            if !choices.isEmpty { say("Which app? Say a number or repeat the name.") }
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
    }
}
