import Foundation

/// Only user-facing milestones go into the live page. The diagnostic log stays separate.
@MainActor public final class LogReport {
    public let url: URL
    private let queue = DispatchQueue(label: "SugarDive.log-report", qos: .utility)
    private let store: Store
    private var entries = [Entry]()
    private var plan = "", checked = ""
    private var closed = false
    private var revision = 0
    private struct Entry: Codable, Sendable {
        let time: Double, kind: String, title: String, body: String
        let history: [String]?, words: String?
    }

    public init(_ log: URL) {
        url = log.appendingPathExtension("html")
        store = Store(url)
    }

    public func record(_ line: String, at time: Date = Date()) {
        func between(_ start: String, _ end: String) -> String {
            guard let a = line.range(of: start), let b = line.range(of: end, options: .backwards),
                  a.upperBound <= b.lowerBound else { return "" }
            return String(line[a.upperBound..<b.lowerBound])
        }
        switch line {
        case "listening on": add("Listening started", "", at: time)
        case "listening off": add("Listening stopped", "", at: time)
        case "stop": add("Service stopped", "", at: time)
        case _ where line.hasPrefix("HISTORY "):
            add("Context", String(line.dropFirst(8)), at: time)
        case _ where line.hasPrefix("INTERRUPTED"):
            add("Interrupted", String(line.dropFirst(12)), line, at: time)
        case _ where line.hasPrefix("RETRY "): add("Retry", String(line.dropFirst(6)), at: time)
        case _ where line.hasPrefix("PLAN "):
            plan = line
            checked = ""
            let action = line.components(separatedBy: " target #")[0].components(separatedBy: ", chosen by")[0]
            add("Plan", String(action.dropFirst(5)), line, at: time)
        case _ where line.hasPrefix("CHECKED "): checked = line
        case _ where line.hasPrefix("Pause ") || line.hasPrefix("Stop · ") || line.hasPrefix("Input · ") || line.hasPrefix("停顿 ") || line.hasPrefix("立即停止 · ") || line.hasPrefix("输入 · "):
            guard let split = line.range(of: " · ") else { break }
            add(String(line[..<split.lowerBound]), String(line[split.upperBound...]), at: time)
        case _ where line.hasPrefix("DONE「"):
            add("Executed", between("DONE「", "」 in "), [plan,checked,line].filter { !$0.isEmpty }.joined(separator: "\n"), at: time)
        case _ where line.hasPrefix("OBSERVED "): add("Observation", String(line.dropFirst(9)), at: time)
        case _ where line.hasPrefix("END "): add("Reply", String(line.dropFirst(4)), at: time)
        case _ where line.hasPrefix("FAILED ") && !line.hasPrefix("FAILED model "):
            add("Failed", String(line.dropFirst(7).prefix(100)), line, at: time)
        default: break
        }
    }

    public func add(_ kind: String, _ title: String, _ body: String = "", history: [String]? = nil, words: String? = nil, at time: Date = Date()) {
        entries.append(Entry(time: time.timeIntervalSince1970 * 1000, kind: kind, title: title, body: body, history: history, words: words))
        publish()
    }

    private func publish() {
        revision += 1
        let current = revision
        // Coalesce events delivered in the same turn, without waiting for a quiet microphone.
        Task { [weak self] in
            guard let self, current == self.revision, !self.closed else { return }
            try? await self.save()
        }
    }

    public func save() async throws {
        let work = writer()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    public func finish() {
        closed = true
        let work = writer()
        queue.sync { try? work() }
    }

    private func writer() -> @Sendable () throws -> Void {
        let batch = entries
        entries.removeAll(keepingCapacity: true)
        return { [store] in try store.append(batch) }
    }

    /// Accessed only on queue. Each block is inert JSON encoded as base64. The small
    /// update file lets an open page poll without loading the full archive on each tick.
    private final class Store: @unchecked Sendable {
        let url: URL
        private var token = ""
        private var pending: [Entry] = []
        private var cursor = ""
        private var live = [(id: String, data: String)]()
        init(_ url: URL) { self.url = url }
        func append(_ batch: [Entry]) throws {
            pending += batch
            let fm = FileManager.default
            if token.isEmpty {
                if fm.fileExists(atPath: url.path) {
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let header = String(decoding: try file.read(upToCount: 128) ?? Data(), as: UTF8.self)
                    guard let key = header.components(separatedBy: "\n").first?.dropFirst(5).prefix(36),
                          UUID(uuidString: String(key)) != nil else { throw CocoaError(.fileReadCorruptFile) }
                    // Refresh the viewer once for older archives, preserving every event block.
                    let viewer = "<!-- \(key) -->\n" + LogReport.page.replacingOccurrences(of: "__TOKEN__", with: String(key))
                    try file.seek(toOffset: 0)
                    let head = try file.read(upToCount: viewer.utf8.count + 4096) ?? Data()
                    let end = Data("</script>".utf8)
                    if !head.starts(with: viewer.utf8), let boundary = head.range(of: end)?.upperBound {
                        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                        defer { try? fm.removeItem(at: tmp) }
                        guard fm.createFile(atPath: tmp.path, contents: Data(viewer.utf8), attributes: [.posixPermissions: 0o600])
                        else { throw CocoaError(.fileWriteUnknown) }
                        let out = try FileHandle(forWritingTo: tmp)
                        defer { try? out.close() }
                        try out.seekToEnd()
                        try file.seek(toOffset: UInt64(boundary))
                        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
                            try out.write(contentsOf: chunk)
                        }
                        try out.synchronize()
                        guard rename(tmp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
                    }
                    token = String(key)
                } else {
                    let key = UUID().uuidString
                    let content = "<!-- \(key) -->\n" + LogReport.page.replacingOccurrences(of: "__TOKEN__", with: key)
                    guard fm.createFile(atPath: url.path, contents: Data(content.utf8), attributes: [.posixPermissions: 0o600])
                    else { throw CocoaError(.fileWriteUnknown) }
                    token = key
                }
            }
            if !pending.isEmpty {
                let id = UUID().uuidString
                let data = try JSONEncoder().encode(pending).base64EncodedString()
                let block = "\n<script type=\"application/octet-stream\" id=\"\(id)\">\(data)</script>\n"
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                let offset = try file.seekToEnd()
                do { try file.write(contentsOf: Data(block.utf8)) }
                catch { try? file.truncate(atOffset: offset); throw error }
                pending.removeAll()
                live.append((id,data))
                if live.count > 16 { live.removeFirst() }
                cursor = id
            }
            guard !cursor.isEmpty else { return }
            let blocks = live.map { "['\($0.id)','\($0.data)']" }.joined(separator: ",")
            let html = """
            <!doctype html><meta charset="utf-8"><script>
            if(self!==top&&location.hash==='#\(token)'){
              const blocks=[\(blocks)],i=blocks.findIndex(b=>b[0]===location.search.slice(1).split('&')[0])
              parent.postMessage({token:'\(token)',gap:i<0,blocks:i<0?[]:blocks.slice(i+1)},'*')
            }
            </script>
            """
            let tmp = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
            defer { try? fm.removeItem(at: tmp) }
            guard fm.createFile(atPath: tmp.path, contents: Data(html.utf8), attributes: [.posixPermissions: 0o600]),
                  rename(tmp.path, url.appendingPathExtension("live.html").path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    nonisolated private static let page = #"""
<!doctype html><html lang="en"><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src file:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>SugarDive · Timeline</title>
<style>
:root{color-scheme:light dark;--bg:#f6f8fb;--card:white;--ink:#202d40;--sub:#58687d;--line:#dce4ed;--accent:#007568}
@media(prefers-color-scheme:dark){:root{--bg:#10151c;--card:#19212c;--ink:#e6edf6;--sub:#a6b7cc;--line:#334051;--accent:#64dac3}}
html{overflow-anchor:none}body{margin:auto;max-width:980px;padding:0 20px 60px;font:15px/1.65 system-ui;background:var(--bg);color:var(--ink)}
header{position:sticky;top:0;background:var(--bg);padding:22px 0 15px;z-index:1;display:flex;align-items:center;gap:14px;flex-wrap:wrap}
h1{font-size:20px;margin:0 auto 0 0}small,time{color:var(--sub)}time{font:13px/26px ui-monospace,monospace}
button,input{font:inherit;border:1px solid var(--line);color:inherit;background:var(--card);border-radius:9px;padding:6px 12px}
input{width:160px}button,summary{cursor:pointer}button:hover,summary:hover,b{color:var(--accent)}
article.pause{margin:10px 0;padding:6px 14px;background:var(--card);border:1px solid var(--line);border-radius:14px}
article.pause section{border:0;padding-left:8px}
article.pause section:before{display:none}
article.pause section>div:first-child{font-size:17px;font-weight:550}
article.pause section>div:first-child b{font-size:12px;background:color-mix(in srgb,var(--accent) 10%,transparent);padding:2px 8px;border-radius:6px}
#pending{margin-left:16px;color:var(--accent)}
.model,.result{padding-top:7px}
.model>div{margin:5px 0;display:flex;gap:14px;align-items:baseline}
.model small{flex-shrink:0}
code{font-size:14px;white-space:pre-wrap}
strong{color:#c65332}
details{font-size:14px;margin:3px 0;color:var(--sub)}
details details{margin:6px 0 6px 12px;padding-left:12px;border-left:2px solid var(--line)}
details small{display:block;margin-top:7px;font-weight:600}
details pre{margin:6px 0;color:var(--ink);background:var(--bg)}
.model>details>summary{color:var(--accent)}
.pause section>details{margin-top:8px;font-size:13px}
.warm section{padding-block:6px}
.session section{padding-block:3px}
article time{padding-left:12px;font-variant-numeric:tabular-nums}
article.pause time{padding-left:0}
article{display:grid;grid-template-columns:96px minmax(0,1fr);align-items:baseline}
section{border-left:1px solid var(--line);padding:10px 0 10px 20px;min-width:0;position:relative}
section:before{content:'';position:absolute;left:-4px;top:19px;width:7px;height:7px;border-radius:50%;background:var(--accent)}
b{font-size:13px;display:inline-block;margin-right:14px}
summary,section{overflow-wrap:anywhere;white-space:pre-wrap}
pre{background:var(--card);border:1px solid var(--line);border-radius:10px;white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.6 ui-monospace,monospace;padding:16px;max-height:55vh;overflow:auto}
[hidden]{display:none}#latest{position:fixed;bottom:16px;right:24px;color:var(--accent)}
@media(max-width:600px){article{grid-template-columns:72px minmax(0,1fr)}article.pause{display:block}article.pause section{padding:2px 0}input{max-width:46vw}time{font-size:11px}section{padding-left:13px}}
</style>
<header><h1>SugarDive　Timeline</h1><small id="state"></small><input type="search" placeholder="Search inputs and outputs" aria-label="搜索Timeline"><button id="refresh">Refresh</button></header>
<small id="info"></small><small id="pending" role="status"></small><main></main><button id="older" hidden>Older entries</button><button id="latest" hidden>Latest ↑</button>
<script>
const token='__TOKEN__'
function blocks(){return [...document.querySelectorAll('script[type="application/octet-stream"]')].map(s=>[s.id,s.textContent])}
function decode(pair){return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(pair[1]),c=>c.charCodeAt(0))))}
document.addEventListener('DOMContentLoaded',()=>{
// file: documents have opaque origins. A private fragment authenticates the hidden reader.
// Only the parent that knows this file's random token can request new rows.
if(self!==top){
 if(location.hash==='#'+token){
  const all=blocks(),i=all.findIndex(b=>b[0]===location.search.slice(1).split('&')[0])
  parent.postMessage({token,blocks:all.slice(i+1)},'*')
 }
}else{
 const $=s=>document.querySelector(s),main=$('main'),q=$('input'),latest=$('#latest'),state=$('#state')
 let cursor="",reader,timer
\#(timeline)
 window.onscroll=()=>{if(scrollY<4)latest.hidden=true}
 latest.onclick=()=>{latest.hidden=true;scrollTo(0,0)}
 q.oninput=filter
 function clear(){clearTimeout(timer);reader?.remove();reader=null}
 window.addEventListener('message',e=>{
  if(!reader||e.source!==reader.contentWindow||e.data?.token!==token)return
  clear();if(e.data.gap){update(true);return}receive(e.data.blocks)
 })
 function receive(batch){
  if(!batch.length)return
  const events=batch.flatMap(decode)
  cursor=batch.at(-1)[0]
  append(events)
 }
 function update(full=false){
  if(reader||document.hidden)return
  reader=document.createElement('iframe');reader.hidden=true
  reader.src=location.href.split(/[?#]/)[0]+(full===true?'':'.live.html')+'?'+cursor+'&'+Date.now()+'#'+token
  timer=setTimeout(()=>{clear();state.textContent='Live updates unavailable. Refresh to reload.'},4000)
  document.body.append(reader)
 }
 $('#refresh').onclick=()=>location.reload()
 document.addEventListener('visibilitychange',update)
 receive(blocks());setInterval(update,1600)
}
})
</script>
"""#
}
