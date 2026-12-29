import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#endif

public func now() -> Double { ProcessInfo.processInfo.systemUptime }

public enum Problem: Error, Equatable {
    case invalid  // The plan makes no sense, whatever the screen shows.
    case stale  // The window, the target or the request changed in the meantime.
    case denied  // Secure input, a missing permission or a covered target.
    case unavailable  // The system refused.
}

/// The closed set of things SugarDive can do. Everything else is a name found on screen.
public enum Op: String, Sendable, CaseIterable {
    case press, doubleClick, rightClick, hover, focus, drag, scroll, type, key, open, quit, hide
    /// Goes to an address, or looks words up, in the browser that the person uses.
    case web
    /// Absolute system volume or screen brightness as an integer percentage.
    case volume, brightness
    /// Puts a slider, such as the one of a video, to a share like 50% or to a time like 3:20.
    case slide
}

public struct Element: Equatable, Sendable {
    public enum Place: Sendable { case window, menu, app }
    public var id: Int, role: String
    /// What the interface calls it, best name first. Empty for an unlabeled control.
    public var names: [String]
    public var rect: CGRect, enabled: Bool, state: String, parent: Int, place: Place
    /// Has an action of its own, as opposed to plain text or a container.
    public var active: Bool
    /// Scrolled out of sight. It has to be brought back before it can be used.
    public var hidden = false
    /// Menu items only: the shortcut and the menus that lead to it.
    public var chord: Chord?, path: [String]
    public init(
        _ id: Int, _ role: String, _ names: [String], _ rect: CGRect = .zero, active: Bool = true,
        enabled: Bool = true, state: String = "", parent: Int = 0, place: Place = .window,
        chord: Chord? = nil, path: [String] = []
    ) {
        self.id = id
        self.role = role
        self.names = names.map { String($0.prefix(90)) }
        self.rect = rect
        self.active = active
        self.enabled = enabled
        self.state = state
        self.parent = parent
        self.place = place
        self.chord = chord
        self.path = path
    }
    public var label: String { names.first ?? "" }
    public var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
    /// Where to click. A checkbox or radio button only responds on its box and title, which sit at the
    /// leading edge, so the center of a stretched one is dead space.
    public var aim: CGPoint {
        guard ["AXCheckBox", "AXRadioButton"].contains(role), rect.width > rect.height * 2 else {
            return center
        }
        return CGPoint(x: rect.minX + rect.height / 2, y: rect.midY)
    }
    public var kind: Kind { Kind(role) }
    public var secure: Bool { role.contains("Secure") }
}

/// Kinds of controls that people name in speech, mapped to accessibility roles.
public enum Kind: Sendable {
    case button, link, field, toggle, tab, menu, row, image, slider, text, area, app, other
    public init(_ role: String) {
        switch role {
        case "AXButton", "AXMenuButton", "AXPopUpButton", "AXDisclosureTriangle", "AXIncrementor":
            self = .button
        case "AXLink": self = .link
        case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField": self = .field
        case "AXCheckBox", "AXSwitch", "AXRadioButton": self = .toggle
        case "AXTab": self = .tab
        case "AXMenuItem", "AXMenuBarItem", "AXMenu": self = .menu
        case "AXRow", "AXCell", "AXOutlineRow": self = .row
        case "AXImage": self = .image
        case "AXSlider": self = .slider
        case "AXStaticText", "AXHeading", "OCR": self = .text
        case "AXScrollArea", "AXWebArea", "AXWindow": self = .area
        case "app": self = .app
        default: self = .other
        }
    }
    /// Whether something of the other kind may be called by this word. People say 按钮 for most things.
    func covers(_ other: Kind, _ element: Element) -> Bool {
        if self == other { return true }
        switch self {
        case .button: return element.active && other != .field && other != .area
        case .tab: return element.role == "AXRadioButton" || other == .link
        case .menu: return ["AXMenuButton", "AXPopUpButton"].contains(element.role)
        case .row: return other == .text || other == .link || other == .image
        case .image: return element.active && other != .field && other != .area
        case .toggle: return other == .tab
        default: return false
        }
    }
}

public struct Snapshot: Sendable {
    public var id: Int, pid: Int32, window: Int, focus: Int?, elements: [Element]
    /// What a list of the window holds beyond what can be seen.
    public var hidden = [Element]()
    /// The read stopped early, so a missing or a counted element proves nothing.
    public var partial: Bool
    /// Not read at all, because somebody is typing a password.
    public var secret = false
    /// What the window is called.
    public var title = ""
    /// The page is not complete yet.
    public var loading = false
    /// The window has the screen to itself.
    public var full = false
    public var bounds: CGRect, time: Double
    public init(
        _ id: Int, _ elements: [Element], pid: Int32 = 1, window: Int = 1, focus: Int? = nil,
        partial: Bool = false, bounds: CGRect = CGRect(x: 0, y: 0, width: 1200, height: 800),
        time: Double = now()
    ) {
        self.id = id
        self.elements = elements
        self.pid = pid
        self.window = window
        self.focus = focus
        self.partial = partial
        self.bounds = bounds
        self.time = time
    }
    public func get(_ id: Int?) -> Element? { id.flatMap { id in elements.first { $0.id == id } } }
}

public struct Chord: Hashable, Sendable {
    public struct Mods: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Mods(rawValue: 1), shift = Mods(rawValue: 2), option = Mods(rawValue: 4),
            control = Mods(rawValue: 8)
    }
    public var key: String, mods: Mods
    public init(_ key: String, _ mods: Mods = []) {
        self.key = key
        self.mods = mods
    }
    /// The share of a slider that 50% or, with a length in seconds, 1:30 stands for.
    public static func share(_ text: String, of length: Double) -> Double? {
        if text.hasSuffix("%") {
            return Double(text.dropLast()).flatMap { (0...100).contains($0) ? $0 / 100 : nil }
        }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil), length > 0 else { return nil }
        let seconds = parts.reduce(0) { $0 * 60 + $1! }
        return seconds <= length ? seconds / length : nil
    }
    public static let named: [String: String] = [
        "return": "↩", "tab": "⇥", "space": "␣", "delete": "⌫", "forwarddelete": "⌦", "escape": "⎋",
        "left": "←", "right": "→",
        "up": "↑", "down": "↓", "pageup": "⇞", "pagedown": "⇟", "home": "↖", "end": "↘",
        "volumeup": "Volume +", "volumedown": "Volume −", "mute": "Mute", "unmute": "Unmute", "play": "Play", "pause": "Pause",
        "next": "Next",
        "previous": "Previous", "brighter": "Brightness +", "darker": "Brightness −",
    ]
    /// The keys that have a name, as the model writes them.
    static let commonKeys = [
        "return", "space", "tab", "escape", "delete", "left", "right", "up", "down", "pageup", "pagedown",
        "home",
        "end", "volumeup", "volumedown", "mute", "unmute", "brightnessup", "brightnessdown", "play", "pause",
        "next", "previous",
    ]
    static let extendedKeys = ["forwarddelete"] + (1...12).map { "f\($0)" }
    static let spoken = commonKeys + extendedKeys
    /// cmd+t, shift+cmd+n, return or volumeup, as people write shortcuts. Nil when there is no such key.
    public init?(written text: String) {
        let parts = text.lowercased().replacingOccurrences(of: " ", with: "").components(separatedBy: "+")
        guard let last = parts.last, !last.isEmpty else { return nil }
        let mods: [String: Mods] = [
            "cmd": .command, "command": .command, "shift": .shift, "option": .option, "opt": .option,
            "alt": .option,
            "ctrl": .control, "control": .control, "fn": [],
        ]
        var m = Mods()
        for p in parts.dropLast() {
            guard let one = mods[p] else { return nil }
            m.insert(one)
        }
        let same = [
            "enter": "return", "esc": "escape", "backspace": "delete", "brightnessup": "brighter",
            "brightnessdown": "darker", "playpause": "play", "plus": "=", "minus": "-",
        ]
        let name = same[last] ?? last
        let plain = "abcdefghijklmnopqrstuvwxyz0123456789=-[];',./\\`".contains(name) && name.count == 1
        guard plain || Chord.named[name] != nil || (1...12).contains(where: { name == "f\($0)" }) else {
            return nil
        }
        self.init(name, m)
    }
    public var symbol: String {
        (mods.contains(.control) ? "⌃" : "") + (mods.contains(.option) ? "⌥" : "")
            + (mods.contains(.shift) ? "⇧" : "") + (mods.contains(.command) ? "⌘" : "")
            + (Chord.named[key] ?? key.uppercased())
    }
}

public struct Scroll: Equatable, Sendable {
    /// Where the view goes: (0, 1) is further down the page, (1, 0) further right.
    public var x: Int, y: Int
    /// Share of the visible area, or 0 for all the way to the edge.
    public var percent: Int
    public init(_ x: Int, _ y: Int, _ percent: Int = 85) {
        self.x = x
        self.y = y
        self.percent = percent
    }
}

public struct Action: Equatable, Sendable {
    public var op: Op, text: String?, submit = false, chord: Chord?, scroll: Scroll?, times = 1
    /// Return only starts a search or a sum here and sends nothing to anybody.
    public var harmless = false
    public init(
        _ op: Op, text: String? = nil, submit: Bool = false, chord: Chord? = nil, scroll: Scroll? = nil,
        times: Int = 1, harmless: Bool = false
    ) {
        self.op = op
        self.text = text
        self.submit = submit
        self.chord = chord
        self.scroll = scroll
        self.times = times
        self.harmless = harmless
    }
}

/// One action on one target, ready to be shown and confirmed.
public struct Plan: Equatable, Sendable {
    public var action: Action, target: Element?, to: Element?
    /// Every word was understood and the name matched exactly. Anything else is a guess.
    /// Counted tab requests dispatch exactly one shortcut per verified snapshot.
    public var tabsRemaining: Int?
    public var currentTab = false
    public var resetNumber = false
    public var seekSeconds: Double?
    public var sure: Bool
    public init(_ action: Action, _ target: Element? = nil, to: Element? = nil, sure: Bool = true) {
        self.action = action
        self.target = target
        self.to = to
        self.sure = sure
    }
    /// Ordinary dictation inserts at the cursor. Calculator input has no field.
    public var replacesQuery: Bool {
        action.op == .type && action.submit && target?.kind == .field
    }
    /// It should make a window, a tab or an app go away, so it can be seen whether it did.
    public var closes: Bool {
        let chord = action.chord ?? (target?.place == .menu ? target?.chord : nil)
        return target?.role == "AXCloseButton" || chord?.key == "w" && chord?.mods.contains(.command) == true
    }
    public func check() throws {
        for e in [target, to].compactMap({ $0 }) {
            guard e.enabled, !e.secure else { throw Problem.denied }
            guard e.place != .window || !e.rect.isEmpty else { throw Problem.invalid }
        }
        let needsTarget: [Op] = [
            .press, .doubleClick, .rightClick, .hover, .focus, .drag, .open, .quit, .slide,
        ]
        guard target != nil || !needsTarget.contains(action.op), (to != nil) == (action.op == .drag),
            to == nil || to?.id != target?.id,
            (action.text != nil) == [.type, .web, .slide, .volume, .brightness].contains(action.op),
            (action.chord != nil) == (action.op == .key), (action.scroll != nil) == (action.op == .scroll),
            (1...60).contains(action.times)
        else { throw Problem.invalid }
        if let count = tabsRemaining {
            guard (1...20).contains(count), [Chord("w", .command), Chord("9", .command)].contains(action.chord ?? Chord("")), action.times == 1 else {
                throw Problem.invalid
            }
        }
        if action.op == .volume || action.op == .brightness {
            guard let value = Int(action.text ?? ""), (0...100).contains(value), action.times == 1 else { throw Problem.invalid }
        }
        if let text = action.text {
            if action.op == .web || action.submit {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.range(of: "^[a-zA-Z][a-zA-Z0-9+.\\-]*:", options: .regularExpression) != nil,
                    Plan.address(value) == nil { throw Problem.denied }
            }
            guard !text.isEmpty, text.utf16.count <= 1000,
                text.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw Problem.invalid }
        }
    }
}
