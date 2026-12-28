import Foundation

/// Only user-facing milestones go into the live page. The diagnostic log stays separate.
@MainActor public final class LogReport {
    public let url: URL
    private let queue = DispatchQueue(label: "SugarDive.log-report", qos: .utility)
    private let store: Store
    private var entries = [Entry]()
    private var plan = "", checked = "", heard = ""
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
        case "listening on": add("开始监听", "", at: time)
        case "listening off": add("停止监听", "", at: time)
        case "stop": add("服务停止", "", at: time)
        case _ where line.hasPrefix("HISTORY "):
            add("上下文", String(line.dropFirst(8)), at: time)
        case _ where line.hasPrefix("INTERRUPTED"):
            add("打断", String(line.dropFirst(12)), line, at: time)
        case _ where line.hasPrefix("HEARD「"): heard = line
        case _ where line.hasPrefix("PLAN "):
            plan = line
            checked = ""
            let action = line.components(separatedBy: " target #")[0].components(separatedBy: ", chosen by")[0]
            add("计划", String(action.dropFirst(5)), line, at: time)
        case _ where line.hasPrefix("CHECKED "): checked = line
        case _ where line.hasPrefix("==== REQUEST「"):
            let reason = line.components(separatedBy: " · ").last ?? ""
            let label = reason.hasPrefix("停顿") || reason == "立即停止" ? reason : "输入"
            add(label, between("as heard「", "」 while"), heard + "\n" + line, at: time)
            heard = ""
        case _ where line.hasPrefix("DONE「"):
            add("执行", between("DONE「", "」 in "), [plan,checked,line].filter { !$0.isEmpty }.joined(separator: "\n"), at: time)
        case _ where line.hasPrefix("WINDOW "):
            add("核验", String(line.dropFirst(7)).replacingOccurrences(of: " after the action", with: ""), line, at: time)
        case _ where line.hasPrefix("VERIFY "): add("核验", String(line.dropFirst(7)), at: time)
        case _ where line.hasPrefix("END "): add("返回", String(line.dropFirst(4)), at: time)
        case _ where line.hasPrefix("FAILED ") && !line.hasPrefix("FAILED model "):
            add("失败", String(line.dropFirst(7).prefix(100)), line, at: time)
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
<!doctype html><html lang="zh"><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src file:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>SugarDive · 时间轴</title>
<style>
:root{color-scheme:light dark;--bg:#f6f8fb;--card:white;--ink:#202d40;--sub:#58687d;--line:#dce4ed;--accent:#007568}
@media(prefers-color-scheme:dark){:root{--bg:#10151c;--card:#19212c;--ink:#e6edf6;--sub:#a6b7cc;--line:#334051;--accent:#64dac3}}
html{overflow-anchor:none}body{margin:auto;max-width:980px;padding:0 20px 60px;font:15px/1.65 system-ui;background:var(--bg);color:var(--ink)}
header{position:sticky;top:0;background:var(--bg);padding:22px 0 15px;z-index:1;display:flex;align-items:center;gap:14px;flex-wrap:wrap}
h1{font-size:20px;margin:0 auto 0 0}small,time{color:var(--sub)}time{font:13px/26px ui-monospace,monospace}
button,input{font:inherit;border:1px solid var(--line);color:inherit;background:var(--card);border-radius:9px;padding:6px 12px}
input{width:160px}button,summary{cursor:pointer}button:hover,summary:hover,b{color:var(--accent)}
article.pause{background:color-mix(in srgb,var(--accent) 8%,transparent);border-radius:7px;margin:3px -8px 9px;padding:0 8px}
article{display:grid;grid-template-columns:145px 1fr;align-items:baseline}
section{border-left:1px solid var(--line);padding:10px 0 10px 20px;min-width:0;position:relative}
section:before{content:'';position:absolute;left:-4px;top:19px;width:7px;height:7px;border-radius:50%;background:var(--accent)}
b{font-size:13px;display:inline-block;margin-right:14px}
summary,section{overflow-wrap:anywhere;white-space:pre-wrap}
pre{background:var(--card);border:1px solid var(--line);border-radius:10px;white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.6 ui-monospace,monospace;padding:16px;max-height:55vh;overflow:auto}
[hidden]{display:none}#latest{position:fixed;bottom:16px;right:24px;color:var(--accent)}
@media(max-width:600px){article{grid-template-columns:112px 1fr}time{font-size:11px}section{padding-left:13px}}
</style>
<header><h1>SugarDive　时间轴</h1><small id="state"></small><input type="search" placeholder="搜索输入和输出"><button id="refresh">刷新</button></header>
<small id="info"></small><main></main><button id="older" hidden>更早记录</button><button id="latest" hidden>查看最新 ↑</button>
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
 const rows=[]
 let cursor="",reader,timer
 function make(p,t,x){const e=document.createElement(t);if(x)e.textContent=x;p.append(e);return e}
 let remaining=0
 const older=$('#older')
 function match(e){
  const term=q.value.trim().toLowerCase()
  return !term||(e.kind+e.title+e.body).toLowerCase().includes(term)
 }
 function loadOlder(){
  const batch=[]
  while(remaining>0&&batch.length<100){
   const e=rows[--remaining]
   if(match(e))batch.push(e)
  }
  main.append(render(batch.reverse()))
  older.hidden=!remaining
 }
 function filter(){
  main.replaceChildren()
  remaining=rows.length
  loadOlder()
 }
 older.onclick=loadOlder
 function reveal(detail,e){
  if(!detail.open||detail.childElementCount>1)return
  if(!e.kind.startsWith('模型输入')){make(detail,'pre',e.body);return}
  const marker='\n\n── 可选指令与参数 ──\n',end=e.body.lastIndexOf(marker)
  const prompt=end<0?e.body:e.body.slice(0,end)
  const user='<|im_start|>user\n',pos=prompt.lastIndexOf(user)
  const turn=pos<0?'':prompt.slice(pos+user.length).split('<|im_end|>')[0]
  make(detail,'small','本轮指令')
  make(detail,'pre',e.title)
  if(e.history){
   make(detail,'small','上下文')
   make(detail,'pre',e.history.join('\n')||'∅')
  }
  function part(label,text){
   const box=make(detail,'details')
   make(box,'summary',label+' · '+text.length+' 字符')
   box.ontoggle=()=>{if(box.open&&box.childElementCount===1)make(box,'pre',text)}
  }
  if(turn)part('用户消息（下方提示词中的原文）',turn)
  part('完整提示词（prompt）',prompt)
  if(end>=0)part('输出限制（grammar，单独传入）',e.body.slice(end+marker.length))
 }
 function render(batch){
  const fragment=document.createDocumentFragment()
  for(const e of batch){
   const a=document.createElement('article'),d=new Date(e.time)
   if(e.kind.startsWith('停顿'))a.className='pause'
   fragment.prepend(a)
   make(a,'time',String(d.getMonth()+1).padStart(2,'0')+'/'+String(d.getDate()).padStart(2,'0')+' '+d.toTimeString().slice(0,8)+'.'+String(d.getMilliseconds()).padStart(3,'0')).title=d.toLocaleString()
   const s=make(a,'section'),detail=e.body?make(s,'details'):null,h=detail?make(detail,'summary'):s
   make(h,'b',e.kind);h.append(document.createTextNode(e.title))
   if(detail)h.setAttribute('aria-label','展开事件详情 '+e.kind)
   if(detail)detail.ontoggle=()=>reveal(detail,e)
  }
  return fragment
 }
 function append(batch){
  const initial=!rows.length,atTop=scrollY<4,oldTop=scrollY,oldHeight=main.offsetHeight
  for(const e of batch)rows.push(e)
  state.textContent='自动更新'
  $('#info').textContent=rows.length?new Date(rows.at(-1).time).toLocaleDateString()+'　·　最新在前':'等待第一条指令…'
  if(!batch.length)return
  if(initial)filter()
  else main.prepend(render(batch.filter(match)))
  if(!atTop){
   window.scrollTo(0,oldTop+main.offsetHeight-oldHeight)
   latest.hidden=false
  }
 }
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
  timer=setTimeout(()=>{clear();state.textContent='自动更新不可用，请刷新'},4000)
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
