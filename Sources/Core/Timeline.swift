/// Group the append-only event stream at display time. A completion may arrive
/// after the next utterance, so match it to its original job within the session.
extension LogReport {
    nonisolated static let timeline = #"""
 const rows=[], jobs=new Map(), calls=new Map()
 let current,previousPage,previousPrefix,activeJob,previousCall,starts=[]
 const pending=$('#pending'),older=$('#older')
 let remaining=0
 function make(p,t,x){const e=document.createElement(t);if(x)e.textContent=x;p.append(e);return e}
 function clock(ms){return new Date(ms).toTimeString().slice(0,8)}
 function start(type,e){
  const row={id:rows.length,type,time:e.time,events:[],loads:[],runs:[],results:[]}
  rows.push(row)
  return row
 }
 // Translate legacy event labels without changing archived prompts or transcripts.
 const legacy={
   "开始说话": "Speech started",
   "服务启动": "Service started",
   "服务停止": "Service stopped",
   "停止监听": "Listening stopped",
   "开始监听": "Listening started",
   "停顿": "Pause",
   "立即停止": "Stop",
   "预加载完成": "Preload complete",
   "预加载结束": "Preload ended",
   "缓存": "Cache",
   "首次读取界面": "First screen",
   "更新上下文": "Context updated",
   "页面变化": "Screen changed",
   "预加载": "Preload",
   "固定提示词": "Base prompt",
   "模型输入": "Model input",
   "模型原始输出": "Raw model output",
   "模型输出": "Model output",
   "耗时": "Timing",
   "开始推理": "Inference started",
   "等待": "Waiting",
   "已取消": "Cancelled",
   "调用失败": "Call failed",
   "执行": "Executed",
   "返回": "Reply",
   "失败": "Failed",
   "打断": "Interrupted",
   "计划": "Plan",
   "核验": "Verification",
   "反馈": "Observation",
   "上下文": "Context",
   "调用记录": "Call log",
   "输入": "Input"
 }
 function group(e){
  const [name,...suffix]=e.kind.split(' ')
  if(Object.hasOwn(legacy,name)){
   e.kind=[legacy[name],...suffix].join(' ').replace(/^Pause ([0-9.]+) 秒$/,'Pause $1 s')
   if(e.kind.startsWith('Preload')&&e.title==='固定提示词')e.title='Base prompt'
  }
  const k=e.kind, id=k.match(/#\d+$/)?.[0], job=k.match(/P\d+$/)?.[0]
  if(k==='Speech started'){starts.push(e);return}
  if(['Service started','Service stopped','Listening stopped','Listening started'].includes(k)){
   if(k==='Service started'){
    jobs.clear();calls.clear();previousPage=previousPrefix=activeJob=previousCall=null
   }
   starts=[];current=previousCall=null
   return rows.at(-1)?.type==='session'?rows.at(-1):start('session',e)
  }
  if(k.startsWith('Pause')||k==='Input'||k==='Stop'){
   previousCall=null
   current=start('turn',e)
   current.trigger=e;current.starts=starts;starts=[]
   return current
  }
  if(/^Preload complete|^Preload ended|^Cache/.test(k)){
   const load=job?jobs.get(job):activeJob
   if(load){load.end=e;return load.row}
   return start('note',e)
  }
  if(['First screen','Context updated','Screen changed'].includes(k)||k.startsWith('Preload')){
   const row=rows.at(-1)?.type==='warm'?rows.at(-1):start('warm',e)
   let load=row.loads.at(-1)
   if(!k.startsWith('Preload')||!load||load.prefix){
    load={row,time:e.time,previousPage,previousPrefix}
    row.loads.push(load)
   }
   if(k.startsWith('Preload')){
    load.prefix=e;activeJob=load
    if(job)jobs.set(job,load)
    if(e.title!=='Base prompt')previousPrefix=e.body
   }else{
    load.page=e;previousPage=e.body
   }
   return row
  }
  if(k.startsWith('Model input')){
   if(!current)current=start('turn',e)
   const last=current.results.at(-1)
   let reason=current.retry
   if(!reason&&previousCall){
    const recent=current.events.lastIndexOf(last)>current.events.lastIndexOf(previousCall.input)
    reason=recent&&last.kind==='Failed'?'Retry after failure':recent&&last.kind==='Executed'?'Next step':'Follow-up'
   }
   const run={row:current,input:e,id,notes:[],reason:reason||''}
   current.retry=null
   current.runs.push(run);previousCall=run
   if(id)calls.set(id,run)
   return current
  }
  if(/^(Raw model output|Model output|Timing|Inference started|Waiting|Cancelled|Call failed)/.test(k)){
   const run=id?calls.get(id):previousCall
   if(run){
    if(k.startsWith('Raw model output')||k.startsWith('Model output'))run.output=e
    else if(k.startsWith('Timing'))run.timing=e
    else if(/^(Cancelled|Call failed)/.test(k))run.error=e
    else run.notes.push(e)
    return run.row
   }
  }
  if(!current)return start('note',e)
  if(k==='Retry')current.retry='Retry · '+e.title
  if(k.startsWith('Model')||k.startsWith('Raw model')||k.startsWith('Call failed'))current.results.push(e)
  if(['Executed','Reply','Failed','Interrupted'].includes(k))current.results.push(e)
  return current
 }
 function match(row){
  const term=q.value.trim().toLowerCase()
  return !term||row.events.some(e=>(e.kind+e.title+e.body).toLowerCase().includes(term))
 }
 function box(parent,label,fill){
  const d=make(parent,'details')
  make(d,'summary',label)
  d.populate=()=>{if(d.childElementCount===1)fill(d)}
  d.ontoggle=()=>{if(d.open)d.populate()}
  return d
 }
 // Prefixes share large fixed instructions. Compare lines without reprinting
 // unchanged blocks. Keep duplicate occurrences, and represent moves as edits.
 function delta(oldText,text){
  if(oldText==null)return text
  if(oldText===text)return ''
  const a=oldText.split('\n'),b=text.split('\n')
  let i=0,n=a.length,m=b.length
  while(i<n&&i<m&&a[i]===b[i])i++
  while(n>i&&m>i&&a[n-1]===b[m-1]){n--;m--}
  const out=[]
  let j=i
  while(i<n||j<m){
   if(i<n&&j<m&&a[i]===b[j]){i++;j++;continue}
   let x=i,y=j
   // Bound lookahead for unrelated pages.
   for(let gap=1;gap<=32;gap++){
    if(i+gap<n&&j<m&&a[i+gap]===b[j]){x=i+gap;break}
    if(j+gap<m&&i<n&&b[j+gap]===a[i]){y=j+gap;break}
   }
   if(x===i&&y===j){if(i<n)x++;if(j<m)y++}
   while(i<x)out.push('− '+a[i++])
   while(j<y)out.push('+ '+b[j++])
  }
  return out.join('\n')
 }
 function comparison(d,label,before,after){
  if(after==null)return
  const change=delta(before,after)
  make(d,'small',label+(before==null?' · First snapshot':change?' · Changes since last snapshot':' · Unchanged'))
  if(change)make(d,'pre',change)
  if(before!=null)box(d,'Full '+label,el=>make(el,'pre',after))
 }
 function loadDetails(d,l){
  if(l.page)comparison(d,'Screen',l.previousPage,l.page.body)
  comparison(d,'Preload text',l.previousPrefix,l.prefix?.body)
  if(l.end)make(d,'small',l.end.title.replace(/read (\d+) wrote \d+ in (\d+) ms/,'$1 new tokens · $2 ms'))
 }
 function warm(s,row){
  const list=row.loads, last=list.at(-1)
  const label='Preload × '+list.length+'　'+(last.page?.title||last.prefix?.title||'')
  box(s,label,d=>{
   for(const l of list){
    const job=l.prefix?.kind.match(/P\d+$/)?.[0]||''
    const spent=l.end?.title.match(/\d+ ms/)?.[0]||l.end?.title||'Timing unavailable'
    const title=[clock(l.time),job,l.page?.kind||l.prefix?.title||'Preload',spent].filter(Boolean).join(' · ')
    box(d,title,b=>loadDetails(b,l))
   }
  })
 }
 function model(s,run){
  const e=run.input
  const marker=e.body.includes('\n\n── Output grammar ──\n')?'\n\n── Output grammar ──\n':'\n\n── 可选指令与参数 ──\n'
  const end=e.body.lastIndexOf(marker)
  const elapsed=run.timing?.title.match(/\d+ ms/)?.[0]
  const line=make(s,'div');line.className='model'
  box(line,[run.reason,'Full model input',run.id,elapsed].filter(Boolean).join(' · '),d=>{
   make(d,'pre',end<0?e.body:e.body.slice(0,end))
   if(end>=0)box(d,'Output constraints (grammar sent separately)',b=>make(b,'pre',e.body.slice(end+marker.length)))
   if(run.notes.length||run.timing)box(d,'Inference and cache',b=>{
    make(b,'pre',[...run.notes.map(n=>n.title),run.timing?.body].filter(Boolean).join('\n'))
    make(b,'small','Reused tokens come from a matching prefix of a preload or an earlier call. New input counts tokens processed for this call. Generated counts output tokens.')
   })
  })
  if(run.output){
   const out=make(line,'div')
   make(out,'small','Model output')
   make(out,'code',run.output.title)
  }
  if(run.error?.kind.startsWith('Cancelled')){
   if(!run.row.results.some(takeover))make(s,'small','Request cancelled')
  }else if(run.error)make(s,'strong',run.error.kind+' '+run.error.body)
 }
 function takeover(e){
  return e.kind==='Reply'&&['Stopped when you took control','Cancelled when you took control'].includes(e.title)
 }
 function render(row){
  const a=document.createElement('article')
  a.className=row.type==='turn'?'pause':row.type
  a.id='row'+row.id
  const date=new Date(row.time)
  make(a,'time',clock(row.type==='session'?row.events.at(-1).time:row.time)).title=date.toLocaleString()
  const s=make(a,'section'), first=row.events[0]
  if(row.type==='session'){
   const events=row.events,last=events.at(-1)
   const title=last.kind+(events.length>1?' · '+events.length+' events':'')
   if(events.length===1)make(s,'small',title)
   else box(s,title,d=>{for(const e of events)make(d,'div',new Date(e.time).toLocaleString()+'　'+e.kind)})
  }else if(row.type==='warm')warm(s,row)
  else if(row.type==='turn'){
   const trigger=row.trigger||first
   const head=make(s,'div')
   make(head,'b',row.trigger?trigger.kind:'Request')
   head.append(document.createTextNode(trigger.title))
   const inputs=new Map(row.runs.map(run=>[run.input,run]))
   for(const e of row.events){
    if(inputs.has(e)){model(s,inputs.get(e));continue}
    if(!row.results.includes(e))continue
    if(takeover(e)){make(s,'small','Stopped when you took control');continue}
    if(e.kind==='Reply'&&row.runs.at(-1)?.output?.title==='say '+e.title)continue
    const line=make(s,'div');line.className='result'
    make(line,'b',e.kind);line.append(document.createTextNode(e.title))
   }
   const records=row.events.filter(e=>['Plan','Executed','Verification','Observation','Context','Call log'].includes(e.kind))
   if(records.length||row.starts?.length)box(s,'Details',d=>{
    for(const e of [...(row.starts||[]),...records]){
     const label=clock(e.time)+'　'+(e.kind==='Verification'?'Observation':e.kind)
     make(d,'small',label)
     if(e.title)make(d,'div',e.title)
     if(e.body)box(d,'Raw event',b=>make(b,'pre',e.body))
    }
   })
  }else if(first.body)box(s,first.kind+'　'+first.title,d=>make(d,'pre',first.body))
  else make(s,'small',first.kind+'　'+first.title)
  return a
 }
 function loadOlder(){
  let count=0
  while(remaining>0&&count<60){
   const row=rows[--remaining]
   if(match(row)){main.append(render(row));count++}
  }
  older.hidden=!remaining
 }
 function filter(){
  main.replaceChildren();remaining=rows.length;loadOlder()
 }
 older.onclick=loadOlder
 // Live updates only replace affected rows. Keep expanded prompts and diffs open.
 function restore(from,to){
  for(const [index,child] of [...from.children].entries()){
   const next=child.tagName==='DETAILS'
    ? [...to.children].find(node=>node.tagName==='DETAILS'&&node.firstChild.textContent===child.firstChild.textContent)||to.children[index]
    : to.children[index]
   if(!next||next.tagName!==child.tagName)continue
   if(child.open&&next.populate){next.open=true;next.populate()}
   restore(child,next)
   if(child.scrollTop)next.scrollTop=child.scrollTop
  }
 }
 function append(batch){
  if(!batch.length)return
  const initial=!rows.length,atTop=scrollY<4,oldTop=scrollY,oldHeight=main.offsetHeight
  const dirty=new Set()
  for(const e of batch){
   const row=group(e)
   if(row){row.events.push(e);dirty.add(row)}
  }
  pending.textContent=starts.length?'● Speech started　'+clock(starts.at(-1).time):''
  state.textContent='Live'
  $('#info').textContent=new Date(batch.at(-1).time).toLocaleDateString()+'　·　Newest first'
  if(initial)filter()
  else for(const row of dirty){
   if(row.id<remaining)continue
   const old=document.getElementById('row'+row.id)
   if(!match(row)){old?.remove();continue}
   const next=render(row)
   if(old){old.replaceWith(next);restore(old,next)}
   else {
    const below=[...main.children].find(el=>Number(el.id.slice(3))<row.id)
    main.insertBefore(next,below||null)
   }
  }
  if(!atTop){
   window.scrollTo(0,oldTop+main.offsetHeight-oldHeight)
   latest.hidden=false
  }
 }
"""#
}
