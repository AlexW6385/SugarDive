import Foundation

/// Standalone snapshot. Keep screen and model text out of HTML and executable JavaScript.
public enum LogReport {
    public static func generate(_ log: URL) throws -> URL {
        let data = try Data(contentsOf: log)
        let out = log.appendingPathExtension("html")
        let html = page.replacingOccurrences(of: "__LOG__", with: data.base64EncodedString())
        let tmp = out.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
        let fm = FileManager.default
        guard fm.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
        defer { try? fm.removeItem(at: tmp) }
        let file = try FileHandle(forWritingTo: tmp)
        try file.write(contentsOf: Data(html.utf8))
        try file.close()
        guard rename(tmp.path, out.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return out
    }

    private static let page = #"""
<!doctype html><html lang="zh"><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>SugarDive · 本地日志</title>
<style>
:root{color-scheme:light dark;--bg:#f4f6fa;--card:white;--ink:#1d293e;--sub:#52647b;--line:#dce4ed;--accent:#00685c;--warn:#b34718}
@media(prefers-color-scheme:dark){:root{--bg:#10151c;--card:#19212c;--ink:#e6edf6;--sub:#a6b7cc;--line:#334051;--accent:#64dac3;--warn:#ffae72}}
body{background:var(--bg);color:var(--ink);font:15px/1.65 system-ui;margin:0 auto;padding:24px;max-width:1080px}
h1{font-size:23px;margin:0}small,span{color:var(--sub)}nav{position:sticky;top:0;display:flex;gap:9px;background:var(--bg);padding:14px 0;flex-wrap:wrap}
input,select,button,article{background:var(--card);color:inherit;border:1px solid var(--line);border-radius:10px;padding:9px 13px;font:inherit}
input{flex:1;min-width:130px}button,summary,select{cursor:pointer}article{margin:10px 0;padding:14px 18px}
summary:hover,b{color:var(--accent)}strong{font-size:17px}em{font-style:normal;color:var(--warn)}
details details{border-top:1px solid var(--line);padding:8px 0}details details:first-of-type{margin-top:12px}
span{font:12px ui-monospace,monospace}b{display:inline-block;min-width:88px;margin-left:10px}
pre{white-space:pre-wrap;overflow-wrap:anywhere;font:13px/1.62 ui-monospace,monospace;background:var(--bg);padding:14px;border-radius:8px;max-height:65vh;overflow:auto}
summary{overflow-wrap:anywhere}#raw{max-height:none}
</style>
<h1>SugarDive　会话日志</h1>
<small id="info"></small><br><small>本地快照 · 再点卡片日志按钮可更新。含屏幕与输入原文，请勿公开分享。</small>
<nav><input id="q" type="search" placeholder="搜索指令、控件、模型原文或错误"><select id="filter">
<option value="">全部步骤</option><option>语音触发</option><option>屏幕上下文</option><option>模型输入</option><option>模型输出</option><option>决策</option><option>执行核验</option><option>中止与异常</option></select>
<button id="mode">原始日志</button><button id="order">最新在前</button></nav>
<small id="count"></small><main></main>
<script>
const $=s=>document.querySelector(s), raw=new TextDecoder().decode(Uint8Array.from(atob("__LOG__"),c=>c.charCodeAt(0)))
function add(p,t,x){let e=document.createElement(t);e.textContent=x||'';p.append(e);return e}
const stages=[
 [/^(mic |user |HEARD|listening|====)/,'语音触发'],[/^(SCREEN|CONTEXT|OFFERED|relation)/,'屏幕上下文'],
 [/^(MODEL INPUT|FIXED|GRAMMAR|PREFILL)/,'模型输入'],[/^(MODEL OUTPUT|TTFT|CACHE)/,'模型输出'],
 [/^(FAILED|END .*?(失败|未核实|无法|已停|没有|没找到|不符)|ERROR|.*no usable answer)/,'中止与异常'],[/^(AHEAD|RULES|ROUTE|MODEL|JUDGED|PLAN)/,'决策'],
 [/^(CHECKED|DONE|WINDOW|VERIFY|flow|END)/,'执行核验']]
const events=[],groups=[]
let line=0
for(const l of raw.split('\n')){
 line++
 const m=l.match(/^(\d+\.\d\d) (.*)$/)
 if(m||!events.length)events.push({line,t:m?+m[1]:0,x:m?m[2]:l})
 else events.at(-1).x+='\n'+l
}
let group=[],pending=-1
function finish(a){
 if(!a.length)return
 let req=a.find(e=>e.x.startsWith('==== REQUEST')), i=a.indexOf(req)
 let result=a.slice(Math.max(0,i)).filter(e=>/^(flow idle heard「」 says「.+」|FAILED|DONE|STOP .+)/.test(e.x)).at(-1)
 let end=result||a.filter(e=>!e.x.startsWith('mic opened')).at(-1)||a.at(-1)
 let title=req?.x.match(/REQUEST「(.*?)」 as heard/)?.[1]|| (groups.length?'语音与后台事件':'启动与固定提示词')
 let outcome=result?.x.replace(/^flow idle heard「」 says「(.*)」$/,'$1')||'未记录最终结果'
 groups.push({a,title,outcome,duration:Math.max(0,end.t-a[0].t).toFixed(2),req})
}
for(let e of events){
 e.stage=stages.find(([r])=>r.test(e.x))?.[1]||'系统'
 if(pending<0&&/^(mic speech starts|mic part |AHEAD|HEARD|user )/.test(e.x))pending=group.length
 if(e.x.startsWith('==== REQUEST')){
  const split=pending<0?group.length:pending
  finish(group.splice(0,split));pending=-1
 }
 if(/^(flow idle heard「」 says「.+」|listening off)/.test(e.x))pending=-1
 group.push(e)
}
finish(group)
const fixed=events.find(e=>e.x.startsWith('FIXED'))?.x.split('<<<\n')[1]?.split('\n>>>')[0]
$('#info').textContent=(events[0]?.x||'')+'　·　'+groups.filter(g=>g.req).length+' 条指令　·　'+events.length+' 个事件'
let reverse=true,original=false
function render(){
 const main=$('main'),term=$('#q').value.trim().toLowerCase(),stage=$('#filter').value
 main.replaceChildren()
 $('#mode').textContent=original?'返回流程':'原始日志'
 $('#count').textContent=''
 if(original){add(main,'pre',raw).id='raw';return}
 let n=0
 for(const g of reverse?[...groups].reverse():groups){
  if(term&&!g.a.some(e=>e.x.toLowerCase().includes(term)))continue
  const a=g.a.filter(e=>!stage||e.stage===stage)
  if(!a.length)continue
  const d=add(add(main,'article'),'details'),h=add(d,'summary')
  add(h,'strong',g.title);add(h,'span','　L'+g.a[0].line+' · '+g.duration+' s')
  add(h,'div',g.outcome).style.color=/失败|未核实|无法|没找到|错误|已停|FAILED/.test(g.outcome)?'var(--warn)':'var(--sub)'
  let built=false
  d.ontoggle=()=>{
   if(!d.open||built)return
   built=true
   for(const e of a){
    const r=add(d,'details'),s=add(r,'summary')
    add(s,'span','+'+(e.t-g.a[0].t).toFixed(2)+'s · L'+e.line)
    add(s,e.stage==='中止与异常'?'em':'b',e.stage)
    add(s,'small',e.x.split('\n')[0].slice(0,115))
    r.ontoggle=()=>{
     if(!r.open||r.children.length>1)return
     let x=e.x
     if(fixed&&x.startsWith('MODEL INPUT'))x=x.replace('(the fixed instructions, written once at the start of this log)\n',()=>fixed)
     add(r,'pre',x)
    }
    if(term&&e.x.toLowerCase().includes(term))r.open=true
   }
  }
  if(++n===1)d.open=true
 }
 $('#count').textContent=n+' 组　·　时间从本组首个事件开始，L 为原始行号。展开模型输入可读完整提示词。'
}
$('#q').oninput=$('#filter').onchange=()=>{original=false;render()}
$('#mode').onclick=()=>{original=!original;render()}
$('#order').onclick=()=>{reverse=!reverse;$('#order').textContent=reverse?'最新在前':'最早在前';render()}
render()
</script></html>
"""#
}
