import AppKit
import Carbon.HIToolbox
import Core
import CoreAudio

/// The Mac as the flow sees it: one place that joins the window, the menus, the apps and the names.
@MainActor public final class Hands: Desk {
    public let desktop = Desktop(), library = Library()
    /// Set by checks. Other apps can then come to the front, but they are neither read nor touched.
    public var only: pid_t?
    /// Why text on screen could not be read, for the check log.
    public private(set) var reading = ""
    private var recent = [pid_t]()
    private var menuIndex: (pid: pid_t, count: Int, index: Index)?
    private var appIndex: (running: [String: URL], count: Int, front: pid_t?, index: Index, urls: [Int: URL])?
    private var names = [URL: Names]()
    private var before = 0
    /// The app that the system refused to open.
    private var broken: URL?

    public init() {
        if let app = NSWorkspace.shared.frontmostApplication { recent = [app.processIdentifier] }
    }
    private var front: NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == getpid() ? nil : $0 }
    }
    /// Reads what will be needed for this app before anybody asks.
    public func arrived(_ app: NSRunningApplication) async {
        recent.removeAll { $0 == app.processIdentifier }
        recent.insert(app.processIdentifier, at: 0)
        recent = Array(recent.prefix(20))
        guard app.processIdentifier != getpid(), AXIsProcessTrusted(),
            only == nil || only == app.processIdentifier
        else { return }
        _ = await dictionary(app)
        _ = await apps()
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard app.processIdentifier == front?.processIdentifier else { return }
        _ = await menu(app)
        _ = try? await desktop.look(app.processIdentifier)
    }
    /// Loads the shared dictionary once, then lets everything built without it be built again.
    public func prepare() async {
        guard await !library.ready else { return }
        await library.load()
        names = [:]
        menuIndex = nil
    }
    private func dictionary(_ app: NSRunningApplication) async -> Names {
        guard let url = app.bundleURL else { return await library.names(for: nil) }
        if let n = names[url] { return n }
        let n = await library.names(for: url)
        names[url] = n
        return n
    }
    private func menu(_ app: NSRunningApplication, maxAge: Double = 60) async -> Index {
        let pid = app.processIdentifier
        let items = await desktop.menu(pid, maxAge: maxAge)
        if let m = menuIndex, m.pid == pid, m.count == items.count, maxAge > 0 { return m.index }
        let index = Index(items, await dictionary(app))
        menuIndex = (pid, items.count, index)
        return index
    }
    private func apps() async -> (Index, [Int: URL]) {
        var list = await library.apps()
        var running = [String: URL]()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let url = app.bundleURL else { continue }
            running[app.bundleIdentifier ?? url.path] = url
        }
        let front = self.front
        if let a = appIndex, a.running == running, a.count == list.count, a.front == front?.processIdentifier
        {
            return (a.index, a.urls)
        }
        // 浏览器 is the one in front, or else the one that opens links.
        let roles = [("浏览器", "https://example.com"), ("邮箱", "mailto:me@example.com")].map { name, link in
            let url = URL(string: link)!
            let mine = NSWorkspace.shared.urlsForApplications(toOpen: url).contains { $0 == front?.bundleURL }
            let first = NSWorkspace.shared.urlForApplication(toOpen: url).flatMap(Bundle.init(url:))
            return (name, mine ? front?.bundleIdentifier : first?.bundleIdentifier)
        }
        let count = list.count
        let known = Set(list.map(\.id))
        list += running.filter { !known.contains($0.key) }.map {
            Library.App(id: $0.key, names: Library.names($0.value), url: $0.value)
        }
        // The ones used last are the likeliest to be asked for.
        var used = [String]()
        for pid in recent {
            guard let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, !used.contains(id)
            else { continue }
            used.append(id)
        }
        list = used.compactMap { id in list.first { $0.id == id } } + list.filter { !used.contains($0.id) }
        var urls = [Int: URL]()
        var items = [Element]()
        for app in list {
            let id = 50_000 + items.count
            urls[id] = running[app.id] ?? app.url
            let role = roles.filter { $0.1 == app.id }.map(\.0)
            items.append(
                Element(
                    id, "app", app.names + role, state: running[app.id] == nil ? "" : "running", place: .app))
        }
        let index = Index(items)
        appIndex = (running, count, front?.processIdentifier, index, urls)
        return (index, urls)
    }
    /// The first time a downloaded app is opened the system asks, and holds back every other app until it
    /// has an answer.
    private static var questioned: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        return list?.contains { $0[kCGWindowOwnerName as String] as? String == "CoreServicesUIAgent" } == true
    }

    // MARK: Desk

    public func look(fresh: Bool, wide: Bool) async throws -> World {
        guard AXIsProcessTrusted(), let app = front, only == nil || only == app.processIdentifier else {
            throw Problem.denied
        }
        let pid = app.processIdentifier
        // While a password is typed the system hides the keyboard from everyone. Stay out as well.
        let secret = IsSecureEventInputEnabled()
        var s = Snapshot(0, [], pid: pid, window: 0)
        s.secret = secret
        if !secret { s = try await desktop.look(pid, fresh: fresh, wide: wide) }
        let names = await dictionary(app)
        let menu = secret ? Index([]) : await menu(app)
        let (index, urls) = await apps()
        func item(_ a: NSRunningApplication?) -> Element? {
            guard let url = a?.bundleURL else { return nil }
            return index.elements.first { urls[$0.id] == url }
        }
        let last = recent.first {
            $0 != pid && $0 != getpid() && NSRunningApplication(processIdentifier: $0) != nil
        }
        return World(
            s, menu: menu, apps: index, names: names, front: item(app),
            previous: item(last.flatMap { NSRunningApplication(processIdentifier: $0) }),
            pointer: await desktop.underPointer(pid))
    }
    public func review(_ t: Ticket) async throws -> Plan {
        before = await desktop.changes
        return try await desktop.review(t)
    }
    public func perform(_ t: Ticket, _ lock: Interlock) async throws {
        let a = t.plan.action
        switch a.op {
        case .open, .quit, .hide:
            try lock.check(t.epoch)
            guard let id = t.plan.target?.id, let url = appIndex?.urls[id] else { throw Problem.stale }
            let app = running(url)
            switch a.op {
            case .open:
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                // The answer can take as long as the app takes to start, or never come. Nobody waits for it:
                // `settle` looks at what is in front.
                broken = nil
                NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
                    guard error != nil else { return }
                    Task { @MainActor in self?.broken = url }
                }
            case .quit: guard app?.terminate() == true else { throw Problem.unavailable }
            default: guard app?.hide() == true else { throw Problem.unavailable }
            }
        case .web:
            try lock.check(t.epoch)
            try await browse(a.text!, t, lock)
        case .key where Media.keys[a.chord!.key] != nil:
            try lock.check(t.epoch)
            // One key does both. With nothing playing 暂停 would start the music, and 静音 said twice would
            // bring the sound back.
            switch a.chord!.key {
            case "pause": guard Media.sounding else { throw Problem.unavailable }
            case "mute": if Media.muted == true { return }
            case "unmute": if Media.muted == false { return }
            default: break
            }
            for _ in 0..<a.times { Media.press(Media.keys[a.chord!.key]!) }
        case .key, .type:
            // An active Chinese input method would swallow Latin letters and turn them into pinyin.
            let source = a.text.map { $0.contains(where: \.isASCII) } == true ? Keyboard.plain() : nil
            if source != nil { try await Task.sleep(nanoseconds: 60_000_000) }
            do { try await desktop.perform(t, lock) } catch {
                if let source { Keyboard.select(source) }
                throw error
            }
            if let source {
                // The app reads the events a moment later. Wait before switching back.
                try? await Task.sleep(nanoseconds: 120_000_000)
                Keyboard.select(source)
            }
        default:
            try await desktop.perform(t, lock)
        }
    }
    /// The browser in front, or else the one that opens links.
    private var browser: URL? {
        let link = URL(string: "https://example.com")!
        let mine = NSWorkspace.shared.urlsForApplications(toOpen: link).first { $0 == front?.bundleURL }
        return mine ?? NSWorkspace.shared.urlForApplication(toOpen: link)
    }
    /// In the browser in front both go into the address field, so the search engine is the one that the person has
    /// chosen there. From another app an address opens as a link does.
    private func browse(_ text: String, _ t: Ticket, _ lock: Interlock) async throws {
        guard let app = browser else { throw Problem.unavailable }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if front?.bundleURL != app {
            if let url = Plan.address(text) {
                NSWorkspace.shared.open(
                    [url], withApplicationAt: app, configuration: config, completionHandler: nil)
                return
            }
            NSWorkspace.shared.openApplication(at: app, configuration: config, completionHandler: nil)
            let start = now()
            while front?.bundleURL != app {
                guard now() - start < 8 else { throw Problem.unavailable }
                try await Task.sleep(nanoseconds: 50_000_000)
                try lock.check(t.epoch)
            }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        let away = front?.processIdentifier != t.snapshot.pid
        guard let pid = front?.processIdentifier else { throw Problem.unavailable }
        let source = Keyboard.plain()
        defer { if let source { Keyboard.select(source) } }
        try await Task.sleep(nanoseconds: 60_000_000)
        // Coming from another app, the page that is open there stays.
        try await desktop.look(up: text, in: pid, apart: away) { try lock.check(t.epoch) }
        try? await Task.sleep(nanoseconds: 120_000_000)
    }
    /// Some apps run from a different place than the one they are listed at.
    private func running(_ url: URL) -> NSRunningApplication? {
        let id = Bundle(url: url)?.bundleIdentifier
        func same(_ app: NSRunningApplication) -> Bool {
            app.bundleURL == url || (id != nil && app.bundleIdentifier == id)
        }
        if let front, same(front) { return front }
        return NSWorkspace.shared.runningApplications.first(where: same)
    }
    public func settle(_ t: Ticket) async -> Echo {
        switch t.plan.action.op {
        case .open:
            guard let id = t.plan.target?.id, let url = appIndex?.urls[id] else { return .silent }
            let start = now()
            var seen = 0
            var help = 0.7
            while now() - start < 25, broken != url, !Task.isCancelled {
                let app = running(url)
                let there = app != nil && app == front
                seen = there ? seen + 1 : 0
                if seen > 2 { return .changed }
                if now() - start > 1, Hands.questioned { return .waiting("系统弹窗在问能不能打开，请先在弹窗里选") }
                // The system can be busy with another app, which may also take the front back when it is up.
                if !there, help < 3, now() - start > help, let app {
                    help += 0.9
                    await desktop.raise(app.processIdentifier)
                }
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            return .silent
        case .quit, .hide:
            try? await Task.sleep(nanoseconds: 200_000_000)
            return .responded
        case .web:
            // The page is read when it is there. Until then the old one would be mistaken for it.
            let start = now()
            var seen = await desktop.changes
            var calm = now()
            while now() - start < 6, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                let new = await desktop.changes
                if new != seen { (seen, calm) = (new, now()) }
                if now() - start > 1, now() - calm > 0.5, front?.bundleURL == browser { return .responded }
            }
            return .responded
        default:
            let echo = await desktop.settle(t, before)
            guard echo == .silent, t.plan.closes else { return echo }
            guard let closed = await desktop.close(t) else { return .silent }
            if closed { return .changed }
            // Its only window stays whatever is done, so the app itself has to go.
            guard let app = front, app.processIdentifier == t.snapshot.pid,
                app.bundleIdentifier != "com.apple.finder", await desktop.windows(t.snapshot.pid) == 1,
                app.terminate()
            else { return .silent }
            for _ in 0..<30 where !app.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
            return app.isTerminated ? .changed : .silent
        }
    }
    public func readText(_ w: World) async throws -> World? {
        guard w.snapshot.window != 0 else { return nil }
        var items = [Element]()
        do { items = try await TextReader.window(w.snapshot.pid, w.snapshot.bounds) } catch {
            reading = "failed: \(error.localizedDescription)"
        }
        guard !items.isEmpty, NSWorkspace.shared.frontmostApplication?.processIdentifier == w.snapshot.pid
        else { return nil }
        var out = w
        out.snapshot.elements += items
        return out
    }
}

@MainActor public enum Keyboard {
    /// For checks: the input methods that the person has turned on, and how to switch to each.
    public static func methods() -> [(name: String, use: () -> Bool)] {
        let all = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return all.compactMap { s in
            func text(_ key: CFString) -> String {
                guard let raw = TISGetInputSourceProperty(s, key) else { return "" }
                return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
            }
            guard text(kTISPropertyInputSourceType) == kTISTypeKeyboardInputMode as String else { return nil }
            return (text(kTISPropertyInputSourceID), { TISSelectInputSource(s) == noErr })
        }
    }
    /// For checks: the way back to what is selected now.
    public static func current() -> () -> Void {
        let old = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        return { if let old { TISSelectInputSource(old) } }
    }
    /// Switches to a plain layout when an input method is active. Returns what to restore.
    static func plain() -> TISInputSource? {
        guard let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(now, kTISPropertyInputSourceType),
            let kind = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String?,
            kind != kTISTypeKeyboardLayout as String,
            let latin = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
            TISSelectInputSource(latin) == noErr
        else { return nil }
        return now
    }
    static func select(_ source: TISInputSource) { TISSelectInputSource(source) }
}

enum Media {
    static let keys: [String: Int32] = [
        "volumeup": NX_KEYTYPE_SOUND_UP, "volumedown": NX_KEYTYPE_SOUND_DOWN, "mute": NX_KEYTYPE_MUTE,
        "unmute": NX_KEYTYPE_MUTE,
        "play": NX_KEYTYPE_PLAY, "pause": NX_KEYTYPE_PLAY, "next": NX_KEYTYPE_NEXT,
        "previous": NX_KEYTYPE_PREVIOUS,
        "brighter": NX_KEYTYPE_BRIGHTNESS_UP, "darker": NX_KEYTYPE_BRIGHTNESS_DOWN,
    ]
    /// Whether anything uses the loudspeaker right now.
    static var sounding: Bool {
        speaker.flatMap { read($0, kAudioDevicePropertyDeviceIsRunningSomewhere) } != 0
    }
    /// Nil when the loudspeaker cannot be muted.
    static var muted: Bool? {
        speaker.flatMap { read($0, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) }.map {
            $0 != 0
        }
    }
    private static var speaker: AudioObjectID? {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    }
    private static func read(
        _ from: AudioObjectID, _ what: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(from, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    static func press(_ key: Int32) {
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)), timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
