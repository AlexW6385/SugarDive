# SugarDive 的执行模型

[阶段总结与已知限制](docs/STATUS.md) · [语音与上下文实验](docs/VOICE-CONTEXT.md)

`Session` 把本地听写送给同一个 `Flow`。桌面接口是 `Desk`，推理接口是 `Mind`。两者都可替换，所以真实应用、假桌面和离线任务图共用生产决策逻辑。测试答案由评分器保管。

## 语音和窗口上下文

监听时，AVFoundation 采集麦克风音频，`Sources/Audio/Microphone.swift` 将音频交给 macOS 的 SFSpeechRecognizer。开启本机识别和中间结果，用屏幕标签和应用名提供识别提示。说话时更新转写，断句后提交。系统听写包不可用时提示用户安装。

`Sources/Core/Context.swift` 按前台进程和窗口限制上下文，保留最近四轮问答和至多五次操作，超时为 120 秒。切换窗口时，旧窗口中的指代可能失效。

操作时优先提供相关控件，读屏问答则优先保留可读文字，有屏幕录制权限时还可用 OCR 补充当前窗口内容。问答路径只返回回复。控件缺少名称、内容被截短或 OCR 没有读到目标时，模型看到的信息可能不完整。

## 指令和目标

普通指令由 Reader、Finder 和系统词典解析，确定结果直接交给 Gate。其余输入走受语法约束的模型。明确的复合指令保留剩余原话，模型输出的 then 仅接受能在原始请求中找到的片段。模型生成的下一行不再当作可直接执行的动作。实际步骤达到 9 个时若仍有剩余，卡片会提示未完成。

`Goal.matches` 根据查找意图选择导航，用户也能用「任务」显式指定。不含分隔步骤的目标由 `Flow.navigate` 处理。每次循环只允许一个动作，子目标是当前选定的控件或搜索动作。没有持久的长计划树。每轮检查依次如下。

1. 读当前窗口，短暂等待加载。密码状态、无法观察或仍在加载时停下。
2. 如果上一步后标题已改变，且包含上一步目标并匹配请求末尾，可直接结束。如果页面明确报告网络或加载错误，并且只有一个对应重试控件，最多尝试一次。
3. 根据界面生成动作语法。窗口没有滚动证据时不提供滚动，缺少搜索入口且用户未请求浏览时不提供搜索。打开应用仅列出请求中出现过的候选。导航不提供自由输入、任意快捷键和 shell 接口。
4. 流式接收 llama.cpp 响应，仅在响应完整且经过解析后提出动作。模型可提问，也可给出 done 和证明文字。证明必须存在于当前标题、标题控件或选中项，有至少两个字符与请求相关。如果有更靠后的具体目标仍待点击，会拒绝提前结束。这类词面检查会漏掉跨语言同义词，也可能把中间页误判为终点。
5. Gate 发放与本轮 epoch 绑定的一次性票据。删除、支付、发送和可能提交内容的回车等关键动作需要确认。普通导航直接执行，无法核实来源的模型输入会停下。确认后再次验证。键鼠接管会撤销规划、执行和验证中的票据。已发送给系统的动作无法回滚。
6. 等待应用反馈后重新读取，比较进程、标题、元素、状态和位置。记录界面变化、无变化或回到旧页。原始目标在内存里完整保留，模型看最近 5 条反馈。相同视图的同一操作不会再发出。两次无进展、8 次操作或 75 秒到期停止。暂停后继续会重置时间预算并保留尝试记录。

## 观察与推理

普通列表以 70 项为基础配额，密集导航界面超过 80 个元素时扩至 110。查询相关项可补充最多 12 个，焦点和窗口按钮另计。按种类分组，导航附加粗略位置与屏外标记。长名称有 90 字符的上游限制。标题纳入缓存键。模型只能使用当前候选，普通路径可尝试按描述再查找或 OCR。无障碍树为空、页面懒加载或名称严重截断仍会丢失目标。

llama.cpp 通过回环地址和临时密钥运行，单槽、6144 上下文，关闭思考。短指令保留预读、暂停预测和前缀缓存。导航改用独立短提示与 96 token 输出上限。普通路径为 160。TTFT 从发出流式请求开始计算，不包含此前启动、预读和语音时间。敏感输入由系统安全输入和 AX 子角色拦截。程序不会下载网页脚本交给 shell 执行。

## 可验证范围

普通动作在 settle 后才写入近期记录。窗口事件只表示有反应。带勾的普通操作仍不能证明用户的完整意图已满足。导航勾号表示标题或选中项通过了上述检查。滚动和滑块优先查询真实 AX 值，时间跳转的方向键回退会复查时间。无法读到进度时不会声称跳转成功。

## From sound to action

| Step | Where |
|---|---|
| Notice speech, recognize it on the device, notice the pause | [Microphone](Sources/Audio/Microphone.swift) |
| Decide when the phrase is over, keep the conversation, ask, confirm, go on | [Flow](Sources/Core/Flow.swift) |
| List every way to read the phrase | [Reader](Sources/Core/Reader.swift) |
| Match the readings with the window, the menus and the apps | [Finder](Sources/Core/Finder.swift) |
| Understand everything else | [Mind](Sources/Core/Mind.swift), [Engine](Sources/Inference/Engine.swift) |
| Compare by sound when the transcript makes no sense | [Ear](Sources/Core/Ear.swift) |
| Read the window, check the target again, act, watch what happens | [Desktop](Sources/Mac/Desktop.swift), [Hands](Sources/Mac/Hands.swift) |

`Core` contains no Mac code. The understanding and the whole conversation are tested without a screen, against a scripted desk.

## Names

Each reading gets a cost, the lowest one wins, and equal ones become a numbered choice.

1. The exact name in the window, then in the menus, then of an app.
2. The same name in the other language. Localized apps ship a table with each text in every language, and so does macOS. That gives about 21,000 pairs without writing one of them.
3. The same or nearly the same sound, similar wording, or a longer name that contains the words. These are guesses, which count only when the model has no answer.
4. Text that an app draws itself, read from a picture of the window. This is slow, so it comes last.

Commands such as 保存 or 全屏 go to the button or menu item of the front app first, so they do what that app means by them. The standard shortcut is used when the app lists none.

## Mishearing

Recognition is less sure than the screen. Names on screen and of apps are given to the recognizer in advance. Of the versions it returns, the first one that makes sense here is taken. The last guess it made while somebody was speaking counts as one more version, because it is sometimes right where the final ones are not. If none makes sense, the sounds are compared with every command and every name that could be meant right now. The closest one counts.

After 切换到 only an open app can be meant. If its name was not understood, the closest one is taken, or the open ones are shown to choose from.

A room is never silent. Speech has to be clearly louder than the room for a tenth of a second, or a little louder for most of half a second, before anything is recognized. A key or the mouse is over before that, and nothing is lost by waiting, because the last 0.8 s are kept. What still gets through mostly comes back as 嗯, which therefore means nothing here. A 确定 that is much softer than the request before it came from somewhere else and does not count.

## Speed

- The window is read when an app comes to the front and when somebody starts to speak, not when the phrase is over.
- 420 毫秒停顿结束单个识别片段。整句需安静 0.85 至 2 秒，取决于指令是否完整。仍在识别时等待，超时放弃残句。执行中的停止和取消可立即打断。
- 明确的提问只允许模型返回文字。指定站点的搜索需核对前台标题或应用名以及站内搜索框。简称匹配存在误判风险。

Chromium, Firefox and Electron describe their pages only when asked. SugarDive asks when a window turns out to be empty, and takes that back when it quits.

## Tried and dropped

- **Answers as numbers or JSON.** Numbers picked the neighbour of what was meant, and JSON took three times as long to write as a short line.
- **Sentence embeddings of macOS** for requests in other words: 新写一封信 was as close to 归档 as to 写邮件.
- Streaming Zipformer scored 7/10 on the early speech set. The app now uses on-device Apple Speech.
- **A table with the Chinese names of common buttons**: the tables of the apps cover more and need no care.

## Limits

- What macOS does not list cannot be used by name, such as icons without a label or the progress bar of some players. Try 显示编号 or 网格 for manual targeting.
- A new page historically took the model 1 to 5 seconds to read. Plain commands do not wait for that.
- Text can only be typed as a whole. There are no commands for editing it by voice.
- Only the front window is operated. Other windows of the same app can be the end of a drag.

## Two languages

A recognizer of macOS knows one language, so each part of a phrase is heard as Chinese while it is spoken and as English right after. What the rules understand from either one is done at once. Otherwise, when the English one heard something, the model works in two steps:

1. It joins both transcripts into the one sentence that was said, with the names of apps and controls as a hint: 帮我点一下那个谢尔 and "bang what then need a share" become 帮我点一下那个Share. The card then shows this sentence.
2. It decides what to do with that sentence, as with any other.

On 20 pairs of transcripts ([pairs](Tests/pairs.json), four from a real voice and the others made up), taking the transcript of the surer recognizer gave the right first step 15 times, handing both to one step 13 times, and joining them first 18 times, in 1.1 s instead of 0.8 s on an M2 with 8 GB. The instructions were adjusted once after seeing these pairs, so this is not a measure for daily use. Each step has its own cache in the server. With a shared one the two steps took 6.8 s.
