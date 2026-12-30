import AppKit
import Core

/// Names the Mac already knows. Every localized app ships a table with its own texts in each language,
/// so what an English button is called in Chinese can be looked up instead of written down here.
public actor Library {
    private var shared: [String: [String]]?
    private var own = [URL: [String: [String]]]()
    public struct App: Sendable { public let id: String, names: [String], url: URL }
    private var found: [App]?, dates = [Date?]()
    public init() {}

    // MARK: Translations

    public func names(for app: URL?) -> Names { Names(own: app.map(table) ?? [:], shared: shared ?? [:]) }
    /// Whether the texts of macOS are ready. The first launch after an update takes a second or two.
    public var ready: Bool { shared != nil }
    public func load() { _ = system() }
    private func table(_ app: URL) -> [String: [String]] {
        if let t = own[app] { return t }
        var t = [String: Set<String>]()
        Library.collect(app.appendingPathComponent("Contents/Resources"), &t)
        let result = t.mapValues { $0.sorted() }
        own[app] = result
        return result
    }
    /// The texts of macOS itself: AppKit, the bundled apps and the pages of System Settings. Read once
    /// per system version and kept as a file. It holds nothing about the person.
    private func system() -> [String: [String]] {
        if let shared { return shared }
        let build =
            (NSDictionary(contentsOfFile: "/System/Library/CoreServices/SystemVersion.plist")?[
                "ProductBuildVersion"] as? String) ?? "?"
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(
                "io.github.AlexW6385.SugarDive")
        let file = folder.appendingPathComponent("names-1-\(build).plist")
        if let d = try? Data(contentsOf: file),
            let t = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: [String]],
            !t.isEmpty
        {
            shared = t
            return t
        }
        var t = [String: Set<String>]()
        let fm = FileManager.default
        for (root, inner) in [
            ("/System/Library/Frameworks/AppKit.framework", "Resources"),
            ("/System/Applications", "Contents/Resources"),
            ("/System/Applications/Utilities", "Contents/Resources"),
            ("/System/Cryptexes/App/System/Applications", "Contents/Resources"),
            ("/System/Library/CoreServices/Finder.app", "Contents/Resources"),
            ("/System/Library/ExtensionKit/Extensions", "Contents/Resources"),
        ] {
            let url = URL(fileURLWithPath: root)
            if root.hasSuffix(".app") || root.hasSuffix(".framework") {
                Library.collect(url.appendingPathComponent(inner), &t)
            } else {
                for b in (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] {
                    Library.collect(b.appendingPathComponent(inner), &t)
                }
            }
        }
        let result = t.mapValues { $0.sorted() }
        shared = result
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? PropertyListSerialization.data(fromPropertyList: result, format: .binary, options: 0).write(
            to: file)
        return result
    }
    private static let chinese = ["zh_CN", "zh-Hans", "zh-Hans-CN", "zh_Hans", "zh"],
        english = ["en", "en_US", "en-US", "en_GB", "Base", "English"]
    private static func collect(_ resources: URL, _ t: inout [String: Set<String>]) {
        let fm = FileManager.default
        func strings(_ url: URL) -> [String: Any]? {
            guard let d = try? Data(contentsOf: url), d.count < 6_000_000 else { return nil }
            return (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
        }
        func pair(_ en: Any?, _ zh: Any?) {
            guard let a = en as? String, let b = zh as? String, a != b, (1...60).contains(a.count),
                (1...40).contains(b.count),
                !a.contains("%"), !b.contains("%"), !a.contains("\n")
            else { return }
            let (x, y) = (Core.key(a), Core.key(b))
            guard !x.isEmpty, !y.isEmpty, x != y else { return }
            t[x, default: []].insert(b)
            t[y, default: []].insert(a)
        }
        guard let files = try? fm.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil) else {
            return
        }
        for f in files where f.pathExtension == "loctable" {
            guard let all = strings(f), let zh = chinese.lazy.compactMap({ all[$0] as? [String: Any] }).first
            else { continue }
            let en = english.lazy.compactMap { all[$0] as? [String: Any] }.first ?? [:]
            for (k, v) in zh { pair(en[k] ?? k, v) }
        }
        guard
            let zhFolder = chinese.map({ resources.appendingPathComponent("\($0).lproj") }).first(where: {
                fm.fileExists(atPath: $0.path)
            })
        else { return }
        for f in (try? fm.contentsOfDirectory(at: zhFolder, includingPropertiesForKeys: nil)) ?? []
        where f.pathExtension == "strings" {
            guard let zh = strings(f) else { continue }
            let en =
                english.lazy.compactMap {
                    strings(resources.appendingPathComponent("\($0).lproj/\(f.lastPathComponent)"))
                }.first ?? [:]
            for (k, v) in zh { pair(en[k] ?? k, v) }
        }
    }

    // MARK: Installed apps

    public func apps() -> [App] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        // The folders change when an app is installed or removed.
        let new = ["/Applications", home.path].map {
            (try? fm.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
        }
        if let found, new == dates { return found }
        dates = new
        var out = [App]()
        // Safari and others are listed in two places.
        var seen = Set<String>()
        var folders = [
            "/Applications", "/System/Applications", "/System/Applications/Utilities",
            "/System/Cryptexes/App/System/Applications",
        ]
        .map { URL(fileURLWithPath: $0) }
        folders.append(home)
        folders.append(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        var i = 0
        while i < folders.count, i < 60 {
            let folder = folders[i]
            i += 1
            let list =
                folder.pathExtension == "app"
                ? [folder] : (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in list {
                if url.pathExtension == "app" {
                    let id = Bundle(url: url)?.bundleIdentifier ?? url.path
                    if seen.insert(id).inserted {
                        out.append(App(id: id, names: Library.names(url), url: url))
                    }
                } else if url.pathExtension.isEmpty, folder.path == "/Applications", url.hasDirectoryPath {
                    folders.append(url)
                }
            }
        }
        found = out
        return out
    }
    /// The app under each name it goes by, in both languages.
    static func names(_ app: URL) -> [String] {
        var out = [
            FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        ]
        func add(_ s: Any?) { if let s = s as? String, !s.isEmpty, !out.contains(s) { out.append(s) } }
        add(app.deletingPathExtension().lastPathComponent)
        let resources = app.appendingPathComponent("Contents/Resources")
        let table =
            NSDictionary(contentsOf: resources.appendingPathComponent("InfoPlist.loctable"))
            as? [String: [String: Any]]
        for lang in chinese + english {
            let d =
                table?[lang] ?? NSDictionary(
                    contentsOf: resources.appendingPathComponent("\(lang).lproj/InfoPlist.strings"))
                as? [String: Any]
            for k in ["CFBundleDisplayName", "CFBundleName"] { add(d?[k]) }
        }
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        for k in ["CFBundleDisplayName", "CFBundleName"] { add(info?[k]) }
        if info?["CFBundleIdentifier"] as? String == "com.apple.systempreferences" {
            for alias in ["System Settings", "Settings", "系统设置", "设置"] { add(alias) }
        }
        return out
    }
}
