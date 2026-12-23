import AppKit
import Carbon.HIToolbox
import Core

/// The Mac as the flow sees it: one place that joins the window, the menus, the apps and the names.
@MainActor public final class Hands: Desk {
    public let desktop = Desktop(), library = Library(), translator = Translator()
    /// Lets the front app have the keyboard back before anything is typed.
    public var release: () -> Void = {}
    public var readsScreen = true
    /// Set by checks. Other apps can then come to the front, but they are neither read nor touched.
    public var only: pid_t?
    /// Why text on screen could not be read, for the check log.
    public private(set) var reading = ""
    private var recent = [pid_t]()
    private var menuIndex: (pid: pid_t, count: Int, index: Index)?
    private var appIndex: (running: Set<URL>, index: Index, urls: [Int: URL])?
    private var names = [URL: Names]()
    private var before = 0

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
        let list = await library.apps()
        let running = Set(
            NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(
                \.bundleURL))
        if let a = appIndex, a.running == running { return (a.index, a.urls) }
        var urls = [Int: URL]()
        var items = [Element]()
        let known = Set(list.map(\.url))
        for (names, url) in list + running.subtracting(known).map({ (Library.names($0), $0) }) {
            let id = 50_000 + items.count
            urls[id] = url
            items.append(
                Element(id, "app", names, state: running.contains(url) ? "running" : "", place: .app))
        }
        let index = Index(items)
        appIndex = (running, index, urls)
        return (index, urls)
    }

    // MARK: Desk

    public func look(fresh: Bool, wide: Bool) async throws -> World {
        guard AXIsProcessTrusted(), let app = front, only == nil || only == app.processIdentifier else {
            throw Problem.denied
        }
        let pid = app.processIdentifier
        let s = try await desktop.look(pid, fresh: fresh, wide: wide)
        var names = await dictionary(app)
        await translator.learn(s, names)
        // Asked again because something was not found, so a translation in progress is worth waiting for.
        if fresh { await translator.settle(1) }
        names.learned = await translator.learned
        let menu = await menu(app)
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
            let app = NSWorkspace.shared.runningApplications.first { $0.bundleURL == url }
            switch a.op {
            case .open:
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            case .quit: guard app?.terminate() == true else { throw Problem.unavailable }
            default: guard app?.hide() == true else { throw Problem.unavailable }
            }
        case .key where Media.keys[a.chord!.key] != nil:
            try lock.check(t.epoch)
            for _ in 0..<a.times { Media.press(Media.keys[a.chord!.key]!) }
        case .key, .type:
            release()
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
            // A menu item may be reached through its shortcut, which needs the keyboard as well.
            if t.plan.target?.place == .menu { release() }
            try await desktop.perform(t, lock)
        }
    }
    public func settle(_ t: Ticket) async -> Echo {
        switch t.plan.action.op {
        case .open:
            guard let id = t.plan.target?.id, let url = appIndex?.urls[id] else { return .silent }
            for _ in 0..<60 {
                if NSWorkspace.shared.frontmostApplication?.bundleURL == url { return .changed }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return .silent
        case .quit, .hide:
            try? await Task.sleep(nanoseconds: 200_000_000)
            return .responded
        default: return await desktop.settle(t, before)
        }
    }
    public func readText(_ w: World) async throws -> World? {
        guard readsScreen, w.snapshot.window != 0 else { return nil }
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
    /// For checks: turns on the pinyin input method that comes with macOS.
    public static func pinyin() -> Bool {
        let all = TISCreateInputSourceList(nil, true)?.takeRetainedValue() as? [TISInputSource] ?? []
        let mine = all.filter { s in
            guard let raw = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return false }
            return (Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String).hasPrefix(
                "com.apple.inputmethod.SCIM")
        }
        for s in mine { TISEnableInputSource(s) }
        return mine.contains { TISSelectInputSource($0) == noErr } && plainNeeded
    }
    private static var plainNeeded: Bool {
        guard let now = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let raw = TISGetInputSourceProperty(now, kTISPropertyInputSourceType)
        else { return false }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String != kTISTypeKeyboardLayout
            as String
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
    ]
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
