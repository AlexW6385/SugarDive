import JavaScriptCore
import Testing
@testable import Core

@Test func timelineMatchesLateJobsAndKeepsTurnsSeparate() throws {
    let js = try #require(JSContext())
    let code = """
    const $ = () => ({})
    \(LogReport.timeline)
    function put(kind, title='', body='') {
      const e={kind,title,body,time:0}
      const row=group(e)
      if(row)row.events.push(e)
    }
    put('页面变化','A','旧页面')
    put('预加载 P1','','旧输入')
    put('开始说话')
    put('预加载完成 P1','100 ms')
    put('页面变化','B','新页面')
    put('预加载 P2','','新输入')
    put('停顿 1.23 秒','第一句')
    put('模型输入 #1','第一句','提示词')
    put('预加载完成 P2','200 ms')
    put('停顿 0.82 秒','第二句')
    put('模型输入 #2','第二句','新提示词')
    put('已取消 #1','第一句')
    put('模型原始输出 #2','key cmd+t')
    put('执行','按 ⌘T')
    put('Model input #3')
    put('Failed','unavailable')
    put('Model input #4')
    put('Retry','target changed')
    put('Model input #5')
    """
    js.evaluateScript(code)
    #expect(js.exception == nil)
    func check(_ expression: String) -> Bool {
        js.evaluateScript(expression)?.toBool() == true
    }
    #expect(check("rows[2].runs.map(r=>r.reason).join('|')==='|Next step|Retry after failure|Retry · target changed'"))
    #expect(check("rows[2].trigger.kind==='Pause 0.82 s'"))
    #expect(check("rows.length===3 && rows[0].loads.length===2"))
    #expect(check("rows[0].loads[1].end.title==='200 ms'"))
    #expect(check("rows[0].loads[1].previousPage==='旧页面' && rows[0].loads[1].previousPrefix==='旧输入'"))
    #expect(check("rows[1].runs[0].error.kind==='Cancelled #1' && !rows[2].runs[0].error"))
    #expect(check("rows[1].starts.length===1 && rows[2].results[0].title==='按 ⌘T'"))
    #expect(check(#"delta('A\nB\nC','A\nD\nC')==='− B\n+ D'"#))
    #expect(check(#"delta('A\nB','A\nB')===''"#))
}
