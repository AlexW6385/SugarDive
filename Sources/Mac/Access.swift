import AppKit
import ApplicationServices
import Core

// Thin helpers over the accessibility API. Every call here is a message to another process.

func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
}
func element(_ e: AXUIElement, _ key: String) -> AXUIElement? {
    value(e, key).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
}
private func point(_ v: AnyObject?) -> CGPoint? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}
private func size(_ v: AnyObject?) -> CGSize? {
    guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = point(value(e, "AXPosition")), let s = size(value(e, "AXSize")) else { return nil }
    return CGRect(origin: p, size: s)
}
func process(_ e: AXUIElement) -> pid_t {
    var pid: pid_t = 0
    AXUIElementGetPid(e, &pid)
    return pid
}
func actions(_ e: AXUIElement) -> [String] {
    var names: CFArray?
    return AXUIElementCopyActionNames(e, &names) == .success ? names as? [String] ?? [] : []
}
func contains(_ parent: AXUIElement, _ child: AXUIElement) -> Bool {
    var e: AXUIElement? = child
    for _ in 0..<40 {
        guard let item = e else { return false }
        if CFEqual(item, parent) { return true }
        e = element(item, "AXParent")
    }
    return false
}

/// What one element says about itself, fetched in a single message.
struct Facts {
    var role = "", names = [String](), rect: CGRect?, enabled = true, state = "", titled: AXUIElement?

    private static let keys =
        [
            "AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXPlaceholderValue", "AXPosition",
            "AXSize", "AXEnabled", "AXSelected", "AXTitleUIElement",
        ] as CFArray
    /// Subroles that say more than the role.
    private static let special: Set<String> = [
        "AXSecureTextField", "AXSearchField", "AXCloseButton", "AXMinimizeButton", "AXZoomButton",
        "AXFullScreenButton", "AXSwitch", "AXToggle", "AXTabButton",
    ]
    static let toggles: Set<String> = ["AXCheckBox", "AXSwitch", "AXRadioButton", "AXTab"]
    static let frame: Set<String> = [
        "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
    ]

    init?(_ e: AXUIElement) {
        var raw: CFArray?
        guard
            AXUIElementCopyMultipleAttributeValues(e, Facts.keys, AXCopyMultipleAttributeOptions(), &raw)
                == .success,
            let v = raw as? [AnyObject], v.count == 10, let r = v[0] as? String
        else { return nil }
        role = r
        if let sub = v[1] as? String, Facts.special.contains(sub) {
            role = sub == "AXToggle" ? "AXSwitch" : sub == "AXTabButton" ? "AXTab" : sub
        }
        names = [v[2], v[3], v[4]].compactMap {
            ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        if let p = point(v[5]), let s = size(v[6]) { rect = CGRect(origin: p, size: s) }
        enabled = v[7] as? Bool ?? true
        if v[8] as? Bool == true { state = "selected" }
        if CFGetTypeID(v[9]) == AXUIElementGetTypeID() { titled = (v[9] as! AXUIElement) }
        if Facts.frame.contains(role) { names = [] }
        // The text people type is never read, only text that labels something.
        if ["AXStaticText", "AXHeading"].contains(role), let text = value(e, "AXValue") as? String {
            add(text)
        }
        if ["AXPopUpButton", "AXComboBox"].contains(role), names.isEmpty,
            let text = value(e, "AXValue") as? String
        {
            add(text)
        }
        if Facts.toggles.contains(role), let n = value(e, "AXValue") as? NSNumber { state = n.stringValue }
        if names.isEmpty, let titled {
            add((value(titled, "AXValue") ?? value(titled, "AXTitle")) as? String ?? "")
        }
    }
    mutating func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, !names.contains(t) { names.append(t) }
    }
}
