import AVFoundation
import AppKit
import Audio
import Core
import Inference
import Mac
import SwiftUI

/// Connects the microphone and the panel with the flow. Decisions are made in the flow.
@MainActor final class Session: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var level = 0.0
    let hands = Hands()
    let flow: Flow
    let mic = Microphone(Engine.speech)
    /// The language model, for everything that is not a plain command.
    let engine = Engine()
    /// The last transcript, for tests.
    private(set) var last = ""
    /// The question that is open, and how loud the request for it was.
    private var trackingSpeech = false
    private var readingChanges = false
    private var observedVersion = -1
    private var nextCheck = 0.0, nextScan = 0.0
    private var asked = (question: UUID?.none, strength: Float(0))
    /// The last moment somebody spoke, for tests.
    private var preload = PreloadWindow()
    var lastVoice: Double { preload.lastVoice ?? 0 }
    private var warming: Bool { listening && preload.active(at: now()) }

    private func stopPreloading() {
        preload = PreloadWindow()
        engine.preloading = false
    }
    /// Something can happen soon, so the clock has to run fast.
    var busy: Bool { listening || flow.phase != .idle }
    @Published private(set) var transcript = ""
    var inputLine: String { flow.heard.isEmpty ? transcript : flow.heard }
    @Published private var speechStatus = ""
    private func updateSpeechStatus() {
        let value: String
        if !listening { value = "" }
        else if !mic.running { value = flow.message.isEmpty ? "Starting microphone…" : "" }
        else if mic.recognizing && flow.heard.isEmpty { value = "Transcribing…" }
        else if engine.state == .loading { value = "Loading model…" }
        else if case .failed(let message) = engine.state { value = message }
        else { value = "" }
        if speechStatus != value { speechStatus = value }
    }
    /// The model was downloaded just now.
    private var fresh = false
    /// The microphone waits until the model is there.
    var downloading: Bool { if case .downloading = engine.state { return true } else { return false } }
    /// The bar below the line about the download. Nil at all other times.
    var download: Double? {
        guard case .downloading(let line, let part) = engine.state, detail == line else { return nil }
        return part
    }
    var detail: String {
        if listening && !speechStatus.isEmpty && !flow.needsConfirmation &&
            (flow.phase == .idle || mic.recognizing || engine.state == .loading && flow.phase == .planning) {
            return speechStatus
        }
        if flow.phase == .idle, flow.message.isEmpty || !listening {
            if case .downloading(let line, _) = engine.state { return line }
            if case .failed(let why) = engine.state, !Engine.installed { return why }
            if flow.message.isEmpty, !AXIsProcessTrusted() { return "Click the mic and allow Accessibility access" }
        }
        if flow.phase == .planning {
            return flow.message.hasPrefix("Step ") && flow.message.contains(" · ") ? flow.message : flow.progressPrefix + flow.activity + "…"
        }
        if flow.phase == .preview && !flow.needsConfirmation { return flow.progressPrefix + "Ready · " + flow.message }
        if flow.phase == .verifying { return flow.progressPrefix + "Checking result · " + flow.message }
        return flow.progressPrefix + flow.message
    }
    func stopTask() {
        flow.discardSpeech()
        mic.next()
        flow.cancel("Task stopped")
    }

    init() {
        flow = Flow(hands, mind: engine)
        engine.preloading = false
        flow.changed = { [weak self] in self?.refresh() }
        flow.diagnostic = { [weak self] in self?.write($0) }
        flow.transcribed = { [weak self] text in
            self?.transcript = text
            self?.write("user " + text)
        }
        flow.recognizing = { [weak self] in self?.mic.recognizing == true }
        flow.finalizeSpeech = { [weak self] in self?.mic.finalizeSegment() }
        flow.phraseEnded = { [weak self] in
            self?.trackingSpeech = false
            self?.mic.next()
        }
        flow.sleep = { [weak self] in self?.sleep() }
        // 15 dB softer than the request.
        flow.faint = { [weak self] in
            guard let self, mic.strength > 0 else { return false }
            return mic.strength < asked.strength * 0.03
        }
        mic.began = { [weak self] in
            guard let self, listening else { return }
            if !trackingSpeech {
                trackingSpeech = true
                timeline?.add("Speech started", "")
            }
            preload.heard(at: now())
            engine.preloading = true
            flow.warm()
        }
        mic.voice = { [weak self] in
            guard let self, listening else { return }
            preload.heard(at: now())
        }
        mic.heard = { [weak self] text, final in
            guard let self, listening else { return }
            if text.isEmpty { flow.discardSpeech(); return }
            last = text
            flow.hearing([text], settled: final)
        }
        mic.hints = { [weak self] in
            guard let self else { return "" }
            return Transcript.hints(warming ? flow.labels : [], apps: flow.apps)
        }
        mic.names = { [weak self] in
            guard let flow = self?.flow else { return [] }
            return flow.apps + flow.labels
        }
        mic.failed = { [weak self] why in
            self?.flow.discardSpeech()
            self?.listening = false
            self?.stopPreloading()
            self?.level = 0
            self?.flow.say(why)
        }
        mic.loudness = { [weak self] value in
            guard let self, listening, abs(value - level) > 0.04 || value == 0 && level != 0 else { return }
            level = value
        }
        mic.hint = { [weak self] text in
            guard let flow = self?.flow, flow.heard.isEmpty, flow.phase == .idle else { return }
            flow.say(text)
        }
        engine.note = { [weak self] in self?.write($0) }
        engine.changed = { [weak self] in
            guard let self else { return }
            objectWillChange.send()
            write("model \(engine.state)")
            if fresh, engine.state == .off {
                fresh = false
                flow.say("Ready. Click the mic to speak.")
            }
            if downloading { fresh = true }
            // What is on screen now is the first thing that it reads.
            if warming, engine.state == .ready { flow.warm() }
        }
    }
    private func refresh() {
        objectWillChange.send()
        write("flow \(flow.phase) heard「\(flow.heard)」 says「\(flow.message)」")
        if let t = flow.ticket, t.nonce != asked.question { asked = (t.nonce, mic.strength) }
        Marks.show(flow)
    }

    // MARK: Finding problems

    @Published private(set) var debugLog: URL?
    private var timeline: LogReport?
    func finishLog() { timeline?.finish() }
    func openLog() {
        guard let debugLog, let timeline else { return }
        Task {
            do {
                try await timeline.save()
                let report = timeline.url
                if !NSWorkspace.shared.open(report) { NSWorkspace.shared.activateFileViewerSelecting([report]) }
            } catch { flow.say("Couldn’t create HTML. Showing the raw log.")
                NSWorkspace.shared.activateFileViewerSelecting([debugLog])
            }
        }
    }
    private var log: FileHandle?, written = "", reported = 0.0, ticked = 0.0
    /// `detail` adds everything on screen, what the model reads and every decision. It is off unless asked for.
    func record(to path: String?, detail: Bool = false) {
        let fm = FileManager.default
        let directory = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SugarDive")
        do {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            if path == nil {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
            let file = path.map { URL(fileURLWithPath: $0) }
                ?? directory.appendingPathComponent("history.log")
            if !fm.fileExists(atPath: file.path) {
                guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
                else { throw CocoaError(.fileWriteUnknown) }
            }
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            log = handle
            mic.note = { [weak self] in self?.write("mic " + $0) }
            write("start " + stamp)
            let report = LogReport(file)
            timeline = report
            report.add("Service started", stamp)
            if detail {
                engine.timeline = report
                debugLog = file
                Task { try? await report.save() }
                flow.detail = { [weak self] in self?.write($0) }
                engine.detail = { [weak self] in self?.write($0) }
                write("FIXED INSTRUCTIONS of the model\n<<<\n\(Prompt.start)\n>>>")
            }
        } catch { flow.say("Can’t create log. Check disk space and permissions.") }
    }
    func write(_ line: String) {
        guard let log, line != written || (debugLog != nil && !line.hasPrefix("flow ")) else { return }
        written = line
        if debugLog == nil && line.hasPrefix("user ") {
            timeline?.add("Input", String(line.dropFirst(5)))
        } else if debugLog == nil && line.hasPrefix("flow idle heard「」 says「") && !flow.message.isEmpty {
            timeline?.add("Reply", flow.message)
        } else { timeline?.record(line) }
        do { try log.write(contentsOf: Data("\(String(format: "%.2f", now())) \(line)\n".utf8)) }
        catch {
            self.log = nil
            flow.say("Couldn’t write to the log")
        }
    }

    // MARK: Listening

    func toggle() {
        if listening {
            sleep()
            flow.cancel("")
        } else if !Engine.installed {
            engine.install()
        } else if AXIsProcessTrusted() {
            listen()
        } else {
            Permission.accessibility()
        }
    }
    func listen() {
        trackingSpeech = false
        observedVersion = -1
        write("listening on")
        transcript = ""
        listening = true
        stopPreloading()
        engine.start()
        flow.say("")
        mic.start()
        updateSpeechStatus()
    }
    func sleep() {
        trackingSpeech = false
        write("listening off")
        flow.discardSpeech()
        listening = false
        stopPreloading()
        level = 0
        mic.stop()
        objectWillChange.send()
    }

    // MARK: Events

    func tick() {
        if !listening {
            engine.rest()
            if engine.state == .off { mic.rest() }
        }
        if log != nil {
            // Nothing can be heard or clicked while the main thread is busy.
            let late = now() - ticked - (busy ? 0.04 : 0.5)
            if ticked > 0, late > 0.1 { write("busy for \(Int(late * 1000)) ms") }
            ticked = now()
            if listening, now() - reported > 1 {
                reported = now()
                write("mic " + mic.report())
            }
        }
        updateSpeechStatus()
        flow.tick()
        if listening, trackingSpeech, flow.heard.isEmpty, now() - lastVoice > 2, !mic.recognizing {
            trackingSpeech = false
        }
        guard warming else {
            if engine.preloading { stopPreloading() }
            return
        }
        // AX notifications are cheap; also rescan periodically for apps missing notifications.
        if flow.phase == .idle, !readingChanges, now() >= nextCheck {
            nextCheck = now() + 0.25
            readingChanges = true
            Task {
                defer { readingChanges = false }
                let version = await hands.desktop.changes
                guard warming, flow.phase == .idle, version != observedVersion || now() >= nextScan else { return }
                observedVersion = version
                nextScan = now() + 2
                flow.warm()
            }
        }
    }
    func arrived(_ app: NSRunningApplication) {
        flow.frontChanged()
        Task {
            await hands.arrived(app, preload: warming)
            if warming { flow.warm() }
        }
    }
}
enum Permission {
    static func accessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
