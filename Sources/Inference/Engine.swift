import Core
import Foundation

/// The language model, as a server of its own on this Mac. It only listens on the loopback address, needs a key
/// that changes with every start. Only the download of the model goes online.
@MainActor public final class Engine: Mind {
    public enum State: Equatable, Sendable {
        case missing, off, loading, ready
        case failed(String)
        /// What is going on, and how much is done, from 0 to 1.
        case downloading(String, Double?)
    }
    public private(set) var state = State.off { didSet { if state != oldValue { changed() } } }
    public var changed: () -> Void = {}
    /// For finding problems: how long an answer took and what it was.
    public var note: (String) -> Void = { _ in }
    /// Where Scripts/model puts the server and the weights.
    nonisolated public static let folder =
        // Another place for trying out the download: -modelFolder /path
        UserDefaults.standard.string(forKey: "modelFolder").map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SugarDive/model")
    /// The speech recognizer and its model.
    nonisolated public static var speech: URL { folder.appendingPathComponent("speech") }
    private let port = Int.random(in: 20_000...60_000), key = UUID().uuidString
    private var process: Process?, leash: Pipe?, starting: Task<Void, Error>?
    private var used = 0.0
    private var pressure: DispatchSourceMemoryPressure?
    private var warmup: Task<Void, Never>?
    private var pendingPrefix: String?, cachedPrefix: String?
    private var waiters = [CheckedContinuation<Void, Never>]()
    private var generation = 0
    private var warmNumber = 0
    private var activeWarm: String?
    private var latestScene: Scene?
    private var lastScreen = ""
    public var preloading = true {
        didSet { if !preloading { discardPending(); latestScene = nil; lastScreen = "" } }
    }
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.urlCache = nil
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    public init() {
        if !Engine.installed { state = .missing }
        // The Mac needs its memory more than the model does.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .critical, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.stop() } }
        source.activate()
        pressure = source
    }
    private static var server: URL { folder.appendingPathComponent("server/llama-server") }
    private static var weights: URL {
        let args = CommandLine.arguments
        if args.contains("--test"), let index = args.firstIndex(of: "--weights"), index + 1 < args.count {
            return URL(fileURLWithPath: args[index + 1])
        }
        return folder.appendingPathComponent("weights.gguf")
    }
    public static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: server.path)
            && [weights, speech].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }
    public var memory: Int32? { process.flatMap { $0.isRunning ? $0.processIdentifier : nil } }

    // MARK: Starting and stopping

    private var installing = false
    /// Downloads what is missing.
    public func install() {
        guard !Engine.installed, !installing else { return }
        installing = true
        state = .downloading("Preparing model download…", nil)
        Task {
            do {
                try await Installer.run(into: Engine.folder) { line, part in
                    Task { @MainActor in if self.installing { self.state = .downloading(line, part) } }
                }
                installing = false
                note("model installed")
                state = .off
            } catch {
                installing = false
                note("download failed: \(error)")
                if case Installer.Trouble.space = error {
                    state = .failed("Free about 4 GB for the models")
                } else {
                    state = .failed("Click the mic to resume downloading")
                }
            }
        }
    }
    /// Loads the weights, which takes a few seconds. Called when somebody starts to listen.
    public func start() {
        guard starting == nil else { return }
        guard Engine.installed else {
            install()
            return
        }
        state = .loading
        starting = Task {
            do {
                try launch()
                let deadline = now() + 60
                while true {
                    if (try? await send("health", nil, timeout: 1)) != nil { break }
                    guard process?.isRunning == true, now() < deadline else { throw Problem.unavailable }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                // The instructions are the same every time. Reading them once by themselves keeps them ready.
                timeline?.add("Preload", "Base prompt", Prompt.start)
                let spent = try await read(Prompt.start)
                timeline?.add("Preload complete", spent)
                used = now()
                state = .ready
            } catch {
                stop()
                state = .failed("Model failed to start")
                throw error
            }
        }
    }
    public func stop() {
        latestScene = nil
        lastScreen = ""
        generation += 1
        discardPending()
        cachedPrefix = nil
        starting?.cancel()
        starting = nil
        // The shell that holds the server ends it when this end closes, also if this app crashes.
        try? leash?.fileHandleForWriting.close()
        leash = nil
        process = nil
        if state != .missing { state = .off }
    }
    /// Gives the memory back when nobody has needed the model for a while.
    public func rest(after seconds: Double = 600) { if state == .ready, now() - used > seconds { stop() } }
    private func launch() throws {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments =
            ["-c", "\"$@\" & pid=$!; read _; kill $pid", "sh", Engine.server.path] + [
                "--model", Engine.weights.path, "--host", "127.0.0.1", "--port", String(port), "--api-key",
                key,
                // A checkpoint is where reading can go on after the screen has changed.
                // One request at a time gets all of the graphics processor.
                "--ctx-size", "8192", "--parallel", "1", "--ctx-checkpoints", "8", "--cache-ram", "0",
                "--offline", "--no-webui", "--reasoning", "off", "--log-disable",
            ]
        p.standardInput = pipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        (process, leash) = (p, pipe)
    }

    // MARK: Asking

    /// Whether it still reads what is on screen.
    public private(set) var busy = false
    /// Set while tracing. Gets the whole text that the model reads and what it wrote.
    public var detail: ((String) -> Void)?
    public weak var timeline: LogReport?
    private var callNumber = 0
    private func trace(_ s: Scene, _ words: String) {
        guard let detail else { return }
        var text = Prompt.whole(s, words)
        if text.hasPrefix(Prompt.start) {
            text = "(the fixed instructions, written once at the start of this log)\n" + text.dropFirst(Prompt.start.count)
        }
        detail("MODEL INPUT \(text.count) characters, answers limited to \(s.targets.count) names\n<<<\n\(text)\n>>>")
    }
    // The server has one slot. Only debounce work which has not reached the server.
    // Foreground callers take the slot in order; obsolete background snapshots never queue.
    private func discardPending() {
        warmup?.cancel()
        warmup = nil
        pendingPrefix = nil
    }
    private func acquire() async {
        if !busy { busy = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if !waiters.isEmpty { waiters.removeFirst().resume(); return }
        busy = false
        if let next = latestScene {
            latestScene = nil
            look(next)
        }
    }

    public func look(_ s: Scene) {
        guard preloading, state == .ready else { return }
        if busy { latestScene = s; return }
        let prefix = Prompt.beginning(s)
        guard pendingPrefix != prefix else { return }
        discardPending()
        guard cachedPrefix != prefix else { return }
        pendingPrefix = prefix
        warmup = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled else { return }
            warmup = nil
            pendingPrefix = nil
            guard preloading, !busy, state == .ready else { return }
            busy = true
            defer { release() }
            let epoch = generation
            used = now()
            cachedPrefix = nil
            warmNumber += 1
            let job = "P\(warmNumber)"
            activeWarm = job
            defer { activeWarm = nil }
            let name = String(s.text.prefix(while: { !$0.isNewline }).prefix(80))
            let reason = lastScreen.isEmpty ? "First screen" : lastScreen == s.text ? "Context updated" : "Screen changed"
            lastScreen = s.text
            timeline?.add(reason, "\(name) · \(s.targets.count) candidates", s.text)
            timeline?.add("Preload \(job)", "", prefix)
            if let spent = try? await read(prefix), generation == epoch {
                timeline?.add("Preload complete \(job)", spent)
                cachedPrefix = prefix
                note("model read \(s.targets.count) things, \(spent)")
            } else { timeline?.add("Preload ended " + job, "Incomplete") }
        }
    }
    /// Wait for the same query-independent prefix used by look, without its UI debounce.
    public func benchmarkPreload(_ scene: Scene) async throws {
        let prefix = Prompt.beginning(scene)
        _ = try await read(prefix)
        cachedPrefix = prefix
    }
    public private(set) var benchmarkTokens = (cached: 0, fresh: 0)

    private func read(_ text: String) async throws -> String {
        let start = now()
        if let detail {
            let prefix = text.hasPrefix(Prompt.start) ? String(text.dropFirst(Prompt.start.count)) : text
            detail("PREFILL cache_prompt=true fixed=\(text.hasPrefix(Prompt.start))\n<<<\n\(prefix)\n>>>")
        }
        let body: [String: Any] = ["prompt": text, "n_predict": 0, "cache_prompt": true, "id_slot": 0]
        do {
            let spent = Engine.spent(try await send("completion", body, timeout: 30), since: start)
            detail?("CACHE " + spent)
            return spent
        } catch {
            detail?("CACHE stopped \(error)")
            throw error
        }
    }
    /// What an answer cost: tokens read, tokens written and the time.
    private static func spent(_ answer: [String: Any], since start: Double) -> String {
        let t = answer["timings"] as? [String: Any]
        func n(_ key: String) -> Int { (t?[key] as? NSNumber)?.intValue ?? -1 }
        return "read \(n("prompt_n")) wrote \(n("predicted_n")) in \(Int((now() - start) * 1000)) ms"
    }
    public func think(_ new: Scene, _ words: String) async throws -> String {
        callNumber += 1
        let call = "#\(callNumber)"
        let requested = now()
        timeline?.add("Model input \(call)", new.requestForLog ?? words,
                      Prompt.whole(new, words) + "\n\n── Output grammar ──\n" + new.grammar,
                      history: new.historyForLog + new.progress.map { "Current step · " + $0 }, words: words)
        if busy || state != .ready {
            let cause = activeWarm.map { "Waiting for preload " + $0 } ?? (busy ? "Waiting for previous call" : "Waiting for model startup")
            timeline?.add("Waiting \(call)", cause)
        }
        do {
            return try await generate(new, words, call, requested)
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
            timeline?.add((cancelled ? "Cancelled " : "Call failed ") + call, new.requestForLog ?? words, String(describing: error))
            detail?("FAILED model \(call) for「\(words)」 \(error)")
            throw error
        }
    }

    private func generate(_ new: Scene, _ words: String, _ call: String, _ requested: Double) async throws -> String {
        if state == .off { start() }
        guard let starting else { throw Problem.unavailable }
        try await starting.value
        try Task.checkCancellation()
        let epoch = generation
        let waiting = now()
        discardPending()
        latestScene = nil
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard epoch == generation, state == .ready else { throw Problem.unavailable }
        let waited = Int((now() - waiting) * 1000)
        let prefix = Prompt.beginning(new)
        let reuse = cachedPrefix == prefix
        cachedPrefix = nil
        let s = new
        used = now()
        let body: [String: Any] = [
            "stream": true, "id_slot": 0, "prompt": Prompt.whole(s, words), "n_predict": s.navigating ? 96 : 160, "temperature": 0, "cache_prompt": true,
            "grammar": s.grammar, "stop": ["<|im_end|>"],
        ]
        timeline?.add("Inference started \(call)", reuse ? "Same prefix" : "Prefix changed")
        trace(s, words)
        detail?("GRAMMAR temperature=0 cache_prompt=true max_tokens=\(s.navigating ? 96 : 160)\n\(s.grammar)")
        let start = now()
        let answer = try await completion(body, start: start)
        try Task.checkCancellation()
        guard let text = answer["content"] as? String, answer["truncated"] as? Bool != true else {
            timeline?.add("Model output \(call)", "Incomplete output", answer["content"] as? String ?? "")
            detail?("FAILED model missing or truncated output for「\(words)」 \(answer["content"] as? String ?? "")")
            throw Problem.invalid
        }
        guard generation == epoch else { throw CancellationError() }
        cachedPrefix = prefix
        if let timeline {
            let stats = answer["timings"] as? [String: Any]
            func count(_ key: String) -> String { (stats?[key] as? NSNumber)?.stringValue ?? "unknown" }
            let total = Int((now() - requested) * 1000)
            let timing = "Total \(total) ms · Startup \(Int((waiting - requested) * 1000)) ms · Queue \(waited) ms · Prefix \(reuse ? "unchanged" : "changed") · After dispatch \(Int((now() - start) * 1000)) ms"
            let tokens = "Reused \(count("cache_n")) · New input \(count("prompt_n")) · Generated \(count("predicted_n")) tokens"
            timeline.add("Raw model output \(call)", text, text + "\n\n" + timing + "\n" + tokens)
            timeline.add("Timing \(call)", "\(total) ms · cache_n=\(count("cache_n")) prompt_n=\(count("prompt_n"))", timing + "\n" + tokens)
            detail?("TIMING \(call) \(timing) · \(tokens)")
        }
        if let times = answer["timings"] as? [String: Any] {
            benchmarkTokens = (times["cache_n"] as? Int ?? 0, times["prompt_n"] as? Int ?? 0)
        }
        note("model 「\(words)」 → \(text), \(Engine.spent(answer, since: start))")
        if let detail {
            let t = answer["timings"] as? [String: Any]
            func n(_ key: String) -> String { (t?[key] as? NSNumber).map { "\($0.intValue)" } ?? "?" }
            detail(
                "MODEL OUTPUT for「\(words)」\n<<<\n\(text)\n>>>\n  known already \(n("cache_n")) tokens, read \(n("prompt_n")) in \(n("prompt_ms")) ms, wrote \(n("predicted_n")) in \(n("predicted_ms")) ms, \(Int((now() - start) * 1000)) ms in all")
        }
        return text
    }
    // Measure first content separately. Only a complete, validated response may reach the executor.
    private func completion(_ body: [String: Any], start: Double) async throws -> [String: Any] {
        let (bytes, response) = try await session.bytes(for: request("completion", body, timeout: 14))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.unavailable }
        var text = ""
        var finished = false
        defer {
            if !finished { detail?("MODEL OUTPUT incomplete\n<<<\n\(text)\n>>>") }
        }
        for try await line in bytes.lines where line.hasPrefix("data: ") {
            try Task.checkCancellation()
            guard let chunk = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any]
            else { throw Problem.invalid }
            if let token = chunk["content"] as? String, !token.isEmpty {
                if text.isEmpty { note("TTFT \(Int((now() - start) * 1000)) ms") }
                text += token
            }
            if chunk["stop"] as? Bool == true {
                guard chunk["stop_type"] as? String != "limit", chunk["stopped_limit"] as? Bool != true
                else { throw Problem.invalid }
                var result = chunk
                finished = true
                result["content"] = text
                return result
            }
        }
        throw Problem.invalid
    }
    private func request(_ path: String, _ body: [String: Any]?, timeout: Double) throws -> URLRequest {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!, timeoutInterval: timeout)
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return r
    }
    private func send(_ path: String, _ body: [String: Any]?, timeout: Double) async throws -> [String: Any] {
        let (data, response) = try await session.data(for: request(path, body, timeout: timeout))
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw Problem.unavailable }
        return object
    }
}
