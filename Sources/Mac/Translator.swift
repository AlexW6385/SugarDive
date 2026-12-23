import Core
import Foundation

#if canImport(Translation)
    import Translation
#endif

/// Chinese names for English controls that no app or system dictionary lists, such as the buttons of a
/// web page. They come from the offline translation of macOS and are kept in memory only.
public actor Translator {
    public enum State: Sendable { case ready, missing, unsupported }
    private var known = [String: [String]](), asked = Set<String>(), job: Task<Void, Never>?
    public init() {}

    public static func state() async -> State {
        #if canImport(Translation)
            if #available(macOS 26, *) {
                switch await LanguageAvailability().status(
                    from: .init(identifier: "en"), to: .init(identifier: "zh-Hans"))
                {
                case .installed: return .ready
                case .supported: return .missing
                default: return .unsupported
                }
            }
        #endif
        return .unsupported
    }
    public var learned: [String: [String]] { known }
    /// Starts translating what is new on screen. Returns at once.
    public func learn(_ s: Snapshot, _ names: Names) {
        let new = s.elements.filter { $0.active && $0.label.count > 1 && $0.label.count <= 40 }.map(\.label)
            .filter { l in
                !l.contains { $0.unicodeScalars.first.map { (0x3400...0x9FFF).contains($0.value) } ?? false }
                    && l.contains(where: \.isLetter) && names.others(l).isEmpty && !asked.contains(key(l))
            }
        guard !new.isEmpty else { return }
        let list = Array(Set(new).prefix(80))
        asked.formUnion(list.map(key))
        let before = job
        job = Task {
            await before?.value
            let found = await Translator.translate(list)
            for (label, text) in found where key(text) != key(label) {
                known[key(label), default: []].append(text)
            }
            // A long session on the web should not grow without end.
            if known.count > 5000 { (known, asked) = ([:], []) }
        }
    }
    /// Waits for a running translation, but not for long.
    public func settle(_ limit: Double) async {
        guard let job else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await job.value }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(limit * 1e9)) }
            await group.next()
            group.cancelAll()
        }
    }
    static func translate(_ list: [String]) async -> [(String, String)] {
        #if canImport(Translation)
            if #available(macOS 26, *), await state() == .ready {
                let session = TranslationSession(
                    installedSource: .init(identifier: "en"), target: .init(identifier: "zh-Hans"))
                let requests = list.map { TranslationSession.Request(sourceText: $0, clientIdentifier: $0) }
                guard let answers = try? await session.translations(from: requests) else { return [] }
                return answers.compactMap { a in a.clientIdentifier.map { ($0, a.targetText) } }
            }
        #endif
        return []
    }
}
