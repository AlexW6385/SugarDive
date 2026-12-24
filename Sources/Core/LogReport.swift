import Foundation

/// Only user-facing milestones go into the live page. The diagnostic log stays separate.
@MainActor public final class LogReport {
    public let url: URL
    private let queue = DispatchQueue(label: "SugarDive.log-report", qos: .utility)
    private let token = UUID().uuidString
    private var entries = [Entry]()
    private var plan = "", checked = "", heard = ""
    private var closed = false
    private var revision = 0
    private struct Entry: Codable, Sendable {
        let time: Double, kind: String, title: String, body: String
    }

    public init(_ log: URL) {
        url = log.appendingPathExtension("html")
    }

    public func record(_ line: String, at time: Date = Date()) {
        func between(_ start: String, _ end: String) -> String {
            guard let a = line.range(of: start), let b = line.range(of: end, options: .backwards),
                  a.upperBound <= b.lowerBound else { return "" }
            return String(line[a.upperBound..<b.lowerBound])
        }
        if line.hasPrefix("HEARD「") { heard = line; return }
        if line.hasPrefix("PLAN ") { plan = line; checked = ""; return }
        if line.hasPrefix("CHECKED ") { checked = line; return }
        if line.hasPrefix("==== REQUEST「") {
            let request = between("REQUEST「", "」 as heard")
            let original = between("as heard「", "」 while")
            let reason = line.components(separatedBy: " · ").last ?? ""
            let label = reason.hasPrefix("停顿") || reason == "立即停止" ? reason : "提交指令"
            add(label, request, "识别原文　" + original + "\n\n" + heard + "\n" + line, at: time)
            heard = ""
        } else if line.hasPrefix("MODEL uses the answer") {
            add("处理方式", "复用提前发起的模型请求", line, at: time)
        } else if line.hasPrefix("DONE「") {
            let method = plan.contains("chosen by the model") ? "模型选择" : "直接执行"
            let raw = [plan,checked,line].filter { !$0.isEmpty }.joined(separator: "\n")
            add(method, between("DONE「","」 in "), raw, at: time)
        } else if line.hasPrefix("WINDOW ") {
            let status: String
            if line.hasPrefix("WINDOW changed") { status = "窗口内容已变化" }
            else if line.hasPrefix("WINDOW responded") { status = "窗口有响应，未确认目标是否达成" }
            else if line.hasPrefix("WINDOW silent") { status = "未检测到窗口响应" }
            else { status = "需要你确认或继续操作" }
            add("操作后检查", status, line, at: time)
        } else if line.hasPrefix("VERIFY tabs=") {
            let actual = between("tabs=", " expected="), expected = between("expected=", " attempt=")
            let status = actual == "-1" ? "暂时无法读取标签页数量" : "当前 \(actual) 个标签页，预期 \(expected) 个"
            add("标签页检查", status, line, at: time)
        } else if line.hasPrefix("END ") {
            let message = String(line.dropFirst(4))
            guard !entries.isEmpty, entries.last?.body != "say " + message else { return }
            add("结果", message, line, at: time)
        } else if line.hasPrefix("FAILED "), !line.hasPrefix("FAILED model ") {
            add("未完成", "操作失败，展开查看原因", plan + "\n" + line, at: time)
        }
    }

    public func add(_ kind: String, _ title: String, _ body: String = "", at time: Date = Date()) {
        entries.append(Entry(time: time.timeIntervalSince1970 * 1000, kind: kind, title: title, body: body))
        publish()
    }

    public static func explain(_ output: String) -> String {
        let parts = output.components(separatedBy: "\n")
        let step = parts[0].split(separator: " ", maxSplits: 1)
        guard let verb = step.first else { return "未返回内容" }
        let labels = ["click":"点击","double":"双击","right":"右键点击","drag":"拖动","slide":"调整滑块",
                      "scroll":"滚动","type":"输入文字","key":"按键","search":"搜索","go":"访问网址",
                      "calc":"计算","open":"打开应用","quit":"退出应用","say":"回答","none":"不执行操作",
                      "done":"判断已完成","ask":"询问"]
        guard let label = labels[String(verb)] else { return output }
        let value = step.count > 1 ? " " + step[1] : ""
        return label + value + (parts.dropFirst().first == "more" ? "，随后继续" : "")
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
        { [entries, url, token, closed] in
            let json = try JSONEncoder().encode(entries)
            let html = Self.page.replacingOccurrences(of: "__TOKEN__", with: token)
                .replacingOccurrences(of: "__CLOSED__", with: String(closed))
                .replacingOccurrences(of: "__EVENTS__", with: json.base64EncodedString())
            let tmp = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
            let fm = FileManager.default
            guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600])
            else { throw CocoaError(.fileWriteUnknown) }
            defer { try? fm.removeItem(at: tmp) }
            let file = try FileHandle(forWritingTo: tmp)
            try file.write(contentsOf: Data(html.utf8))
            try file.close()
            guard rename(tmp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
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
body{margin:auto;max-width:980px;padding:0 20px 60px;font:15px/1.65 system-ui;background:var(--bg);color:var(--ink)}
header{position:sticky;top:0;background:var(--bg);padding:22px 0 15px;z-index:1;display:flex;align-items:center;gap:14px;flex-wrap:wrap}
h1{font-size:20px;margin:0 auto 0 0}small,time{color:var(--sub)}time{font:13px/26px ui-monospace,monospace}
button,input{font:inherit;border:1px solid var(--line);color:inherit;background:var(--card);border-radius:9px;padding:6px 12px}
input{width:160px}button,summary{cursor:pointer}button:hover,summary:hover,b{color:var(--accent)}
article{display:grid;grid-template-columns:108px 1fr;align-items:baseline}
section{border-left:1px solid var(--line);padding:10px 0 10px 20px;min-width:0;position:relative}
section:before{content:'';position:absolute;left:-4px;top:19px;width:7px;height:7px;border-radius:50%;background:var(--accent)}
b{font-size:13px;display:inline-block;margin-right:14px}
summary,section{overflow-wrap:anywhere;white-space:pre-wrap}
pre{background:var(--card);border:1px solid var(--line);border-radius:10px;white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.6 ui-monospace,monospace;padding:16px;max-height:55vh;overflow:auto}
[hidden]{display:none}#latest{position:fixed;bottom:16px;right:24px;color:var(--accent)}
@media(max-width:600px){article{grid-template-columns:87px 1fr}time{font-size:11px}section{padding-left:13px}}
</style>
<header><h1>SugarDive　时间轴</h1><small id="state"></small><input type="search" placeholder="搜索输入和输出"><button id="refresh">刷新</button></header>
<small id="info"></small><main></main><button id="latest" hidden>查看最新 ↓</button>
<script>
const token='__TOKEN__', closed=__CLOSED__
function data(){return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('__EVENTS__'),c=>c.charCodeAt(0))))}
// file: documents have opaque origins. A private fragment authenticates the hidden reader.
// Only the parent that knows this file's random token can request new rows.
if(self!==top){
 if(location.hash==='#'+token)parent.postMessage({token,closed,rows:data().slice(parseInt(location.search.slice(1),10))},'*')
}else{
 const $=s=>document.querySelector(s),main=$('main'),q=$('input'),latest=$('#latest'),state=$('#state')
 const rows=[]
 let ended=closed,reader,timer,following=true
 function make(p,t,x){const e=document.createElement(t);if(x)e.textContent=x;p.append(e);return e}
 function filter(){
  const text=q.value.trim().toLowerCase()
  for(const [i,e] of rows.entries())main.children[i].hidden=!!text&&!(e.kind+e.title+e.body).toLowerCase().includes(text)
 }
 function append(batch){
  for(const e of batch){
   const a=make(main,'article'),d=new Date(e.time)
   make(a,'time',d.toTimeString().slice(0,8)+'.'+String(d.getMilliseconds()).padStart(3,'0')).title=d.toLocaleString()
   const s=make(a,'section'),detail=e.body?make(s,'details'):null,h=detail?make(detail,'summary'):s
   make(h,'b',e.kind);h.append(document.createTextNode(e.title))
   if(detail)detail.ontoggle=()=>{if(detail.open&&!detail.querySelector('pre'))make(detail,'pre',e.body)}
   rows.push(e)
  }
  state.textContent=ended?'会话已结束':'自动更新中'
  $('#info').textContent=rows.length?new Date(rows[0].time).toLocaleDateString()+'　·　本地时间　·　展开输入查看完整原文':'等待第一条指令…'
  if(!batch.length)return
  filter()
  if(following&&!q.value&&!document.querySelector('details[open]')&&getSelection().isCollapsed)window.scrollTo(0,document.body.scrollHeight)
  else latest.hidden=false
 }
 window.onscroll=()=>{following=innerHeight+scrollY>=document.body.scrollHeight-50;if(following)latest.hidden=true}
 latest.onclick=()=>{following=true;latest.hidden=true;scrollTo(0,document.body.scrollHeight)}
 q.oninput=filter
 function clear(){clearTimeout(timer);reader?.remove();reader=null}
 window.addEventListener('message',e=>{
  if(!reader||e.source!==reader.contentWindow||e.data?.token!==token)return
  clear();ended=e.data.closed;append(e.data.rows)
 })
 function update(){
  if(reader||document.hidden||ended)return
  reader=document.createElement('iframe');reader.hidden=true
  reader.src=location.href.split(/[?#]/)[0]+'?'+rows.length+'&'+Date.now()+'#'+token
  timer=setTimeout(()=>{clear();state.textContent='自动更新不可用，请刷新'},4000)
  document.body.append(reader)
 }
 $('#refresh').onclick=()=>location.reload()
 document.addEventListener('visibilitychange',update)
 append(data());setInterval(update,1800)
}
</script></html>
"""#
}
