# SugarDive · macOS 本地实时语音操控设计

v0.1 · 2026-12-22 · AlexW6385/SugarDive · 设计稿，尚未在目标机器验证性能

> **给接手的 Codex**　以此仓库为准，先看 §1、§3、§6、§10。先实现可回放的单步闭环，再接入真实系统。不要依赖先前对话、本地草稿、特定软件账号或已安装的模型。文中阈值都是首轮实验起点，不能当作实测结果。

## 1. 用户体验与约束

目标设备是 MacBook Air M2，8 GB 统一内存。用户通常同时打开浏览器，希望用中文夹英文操作前台应用，中途随时改口。操作优先低延迟，普通成功只短暂高亮，必要时浮层显示一句文字，不播报。不做聊天人格、长期记忆或云推理。下载模型和系统语言包可以联网，推理、转写及画面处理留在本机。用户主动要求打开网页时，目标应用本身可能联网。

- **通用**。同一组动作覆盖「点击右上角的收藏」「换左边那个」「下翻半页」「把选中的东西拖到这个文件夹」。这些是验收语料。禁止按网站、Bundle ID、软件产品、固定坐标、按钮名称编写工作流。应用身份只用于授权、隔离、排除自身与复核。第一版不做浏览器扩展。
- **可打断**。用户按 Esc、点停止、说停或实际接管鼠标键盘时，取消旧任务。已经交给系统的动作可能生效，不能声称已回滚。
- **可用性**。待机只留轻量唤醒或快捷键，活跃会话无需重新唤醒。锁屏、睡眠、切换用户、丢失权限立即暂停并清空敏感缓存，明确恢复后再继续。不阻止电脑休眠，不默认开机自启。
- **分期**。先做单显示器、前台窗口、单个推理请求。暂缓跨屏点击、并发 Agent 和原生端到端音视频训练。控件树缺失、受保护画面和高速连续运动场景要能安全停下。

## 2. 架构和进程

主应用优先 Swift、AppKit 非激活面板、SwiftUI 设置页。Swift Concurrency 管理任务。推理服务独立进程，仅允许本机回环地址。先试 TensorFold Metal，适配器可替换。建议 macOS 14+，根据 SDK 做可用性检查。先编译最小原生样例验证工具链；若 Command Line Tools 模块冲突，记录 SDK 与诊断，不修改系统头文件。基础测试不依赖模型、麦克风、登录账号或系统控制权限。

~~~mermaid
flowchart TD
    A[语音或文字] --> B[会话调度器]
    C[系统控件与屏幕帧] --> D[环境快照]
    D --> B
    B --> E[本机模型适配器]
    E --> F[候选动作]
    F --> G[权限与状态复核]
    G --> H[通用执行器]
    H --> I[观察结果]
    I --> B
    B --> J[静默浮层]
    K[停止或人工接管] --> B
    K --> G
~~~

| 建议目录 | 职责 |
|---|---|
| Sources/Core | 值类型、状态机、候选排序、动作校验、时钟。不得依赖 AppKit 或真实模型 |
| Sources/Mac | AXObserver、屏幕采集、Vision、坐标转换、CGEvent、权限与动作核验 |
| Sources/Audio | 音频、人声检测、流式转写、端点判定 |
| Sources/Inference | 能力探测、提示编码、结构化输出、请求取消、模拟后端 |
| Sources/App | 菜单栏、非激活浮层、热键、设置和权限引导 |
| Tests、Fixtures、Bench | 合成界面、虚拟时钟、假执行器、回放与性能分析 |

核心依赖协议，按里程碑逐步实现，无需先生成空目录。Audio 将事件送入统一入口，UI 只订阅状态。

~~~swift
protocol Perceiver {
    func observe(_ query: ObservationQuery) async throws -> Snapshot
}
protocol Planner {
    func capabilities() async throws -> Capabilities
    func decide(_ request: DecisionRequest) async throws -> Proposal
    func cancel(_ id: RequestID) async
}
protocol Executor {
    func commit(_ action: ValidatedAction) async throws -> Receipt
}
protocol Verifier {
    func compare(_ before: Snapshot, _ receipt: Receipt, _ after: Snapshot) -> Outcome
}
~~~

UI 更新在 MainActor；AX 调用在独立串行队列，设置超时，避免目标应用无响应时冻结浮层。音频和视频回调只投递数据。Vision 与大模型重任务限并发。SessionActor 管理目标和任务版本，ActionGate 串行最终提交和撤销。原始 AX 句柄和可变图像缓冲区留在各自适配器内。

## 3. 会话与中断

状态为 idle、listening、planning、preview、executing、verifying、clarifying、paused。监听独立于决策线程。用户可以一边说一边修正。普通推理 API 上通过取消并重发实现，不能假设可以向正在生成的 HTTP 请求追加音频 Token。

1. 开会话时预热所选模型，订阅前台事件。语音事件带 utteranceID、revision、partial/final、text、单调时间。打字直接生成 final。相同 revision 去重，过期事件丢弃。
2. partial 可以提前读界面、筛候选、预测动作。先等稳定分句再提交。试验起点为两次一致前缀与约 350 ms 停顿，遇到「等下」「不要」「改成」或缺参数继续等。绝不根据半句发送、删除或键入正文。
3. 出现新的人声先冻结下一次提交；识别到修正就递增 epoch，取消网络和排队动作，保留已执行事实。新 partial 覆盖旧 partial，避免每个字都触发推理。每个异步返回、确认和最终提交都检查 epoch。
4. Esc、浮层停止与语音停止直接撤销，不依赖模型。全局按键监听不可用时显示明确提示并保留停止按钮。区分人工操作与带自身标记的合成事件。中断拖动和组合键时释放所有按下的鼠标键和修饰键。
5. 一次只允许一个未完成动作。提交后等相关通知或局部变化再读状态。多步模式初始最多 6 步、同一失败最多重观察一次，连续两次无进展暂停。结果不明的点击不得重复提交。
6. 短期状态只保留当前目标、最近指代、最近 3 条已验证动作。退出清空。不得将已经取消的模型计划当作发生过的事实。

**必须覆盖的竞态**：请求 A「点右边的收藏」带 epoch 7、快照 42。用户改口「不，左边的」，冻结后发 epoch 8 的 B。A 晚到，即使输出完全合法也要拒绝。若 A 已提交，重新观察现场，不盲目逆操作。服务端是否真正停止计算与客户端能否丢弃旧结果要分别测。

## 4. 屏幕感知与坐标

采集频率、环境刷新频率和模型推理频率独立。AX（macOS Accessibility）提供语义和可用动作，像素提供外观与变化证据，两者都可能不完整。没有录屏权限也要能使用 AX 路径。

### 4.1 控件树

1. NSWorkspace 跟踪前台进程，AXUIElementCreateApplication 取得应用对象，从 focused window、焦点、当前 sheet 或菜单起步。AXObserver 监听支持的焦点、窗口、销毁、布局和值变化通知。通知只标记缓存失效。不提供通知的应用在收到指令、动作前后主动刷新。
2. 优先焦点、指针附近与用户提及区域，广度优先读取可见子树。首轮 300 节点、100 ms 软预算，超时返回 partial，再局部扩展。优先批量获取 role、title、description、placeholder、enabled、frame、支持动作和父级标签。排除隐藏、离屏、无效、密码框和自身，不默认读取输入框正文。
3. Snapshot 包含 id、capturedAt、pid、windowID、displayID、layoutVersion、focusedID、elements、completeness。元素含局部短 ID、role、短标签、全局矩形、动作、来源、可选父级和可见性。保留仅本次快照有效的 ID → AX 引用映射。没有稳定窗口编号时用原生引用比较身份。滚动后禁止沿用旧列表下标。
4. 用标签、空间关系、焦点、动作可用性和容器顺序排序，起步取 12–24 个，保留同名候选。先定义「第二个」所在列表再排序。列表截断不能证明目标不存在。必要时显示不抢焦点、忽略鼠标事件的编号浮层，接受「第二个」。
5. AX 可能没有颜色或图标语义，也不保证按钮没被遮挡。执行前检查命中、所属窗口、标签与可用性。优先语义操作 AXPress，缺失时走经过验证的坐标。

### 4.2 像素采集和变化区域

- 用户启用视觉才申请录屏权限。SCShareableContent 选择显示器或窗口，SCContentFilter 排除本应用，SCStreamConfiguration 设尺寸、像素格式、minimumFrameInterval 和 queueDepth，SCStream 注册输出并启动。先用单显示器、保持纵横比、长边 1280 像素、最高 10 fps、队列深度 3。光标位置单独读。待机或纯 AX 模式停流。
- 在 SCStreamOutput 的 didOutputSampleBuffer 回调检查有效性和 SCStreamFrameInfo.status。complete 帧才替换图像。idle 表示内容未变，沿用上次有效帧。空白、停流、切屏或重配置时失效。CMSampleBuffer 包含由 IOSurface 支撑的 CVPixelBuffer，提供像素与元数据，不含渲染源代码。
- 回调内禁止 OCR、模型计算、文件编码或网络。容量 1 的最新帧槽覆盖过期帧。尽快释放系统池资源，耗时任务先复制所需区域至自有池，避免占满采集队列。Metal 可裁剪、缩放，HTTP 图像接口仍可能编码和复制，不承诺全程零拷贝。
- dirtyRects 是变化提示。统一坐标后与关注区域相交、合并、留边，试用 80–150 ms 防抖。丢帧时合并未消费的变化范围；元数据缺失或跨版本就重新读取整个目标区域。静止的按钮也可以是目标，背景视频再活跃也不能触发连续推理。屏幕没动时不因时间流逝反复 OCR。
- 选帧时验证捕获流健康、窗口版本和显示器。切屏后等待新帧。受保护画面不可读时停止视觉分支，不利用旧图猜坐标。

### 4.3 OCR 和视觉模型

优先对缩小后的关注区用 Apple Vision VNRecognizeTextRequest，检查中英文支持，先 fast 再按需 accurate 或原分辨率小块。OCR 只证明有字，结合 AX、容器和命中测试判断能否点击。缓存按窗口版本、裁剪区、内容摘要失效。

只有「蓝色星形图标」、无标签自绘内容或结构化候选不足时，才向声明支持 image 的适配器发送一张**新鲜的局部图**、候选编号和指令。优先选择已有 ID。无候选时可返回当前裁剪区内归一化点，必须预览高亮。后端不支持图片就提供编号或可逐层细分的网格。不能把图片的 Base64 当正文交给纯文本模型。

### 4.4 坐标变换

以 Quartz 全局显示坐标作为执行标准，区分 AppKit 底部原点、Quartz 顶部原点、捕获像素和 Vision 归一化坐标。每帧保存源显示器边界、contentRect、有效缩放、裁剪起点、旋转及模型缩放补边变换。逆变换先去 letterbox 和旋转，再按有效内容比例换算，不能固定除以 2。

已转正裁剪图对应 Quartz 矩形 (X,Y,W,H)，Vision 在该图上给出左下原点的框 (x,y,w,h)，中心为 (X+(x+w/2)×W, Y+(1-y-h/2)×H)。模型用左上原点时不要再翻转。测试 1×、2×、非整数缩放、负原点、边缘目标和裁剪。跨屏映射未验证前拒绝跨屏点击。

## 5. 音频与静默反馈

AVAudioEngine 接收音频并重采样为识别器格式，块约 20 ms，短环形缓存保留约 250 ms 起音。切换耳机或断开设备时停止话段、释放 tap、复核设备格式。首版可用 SFSpeechRecognizer，先查 supportsOnDeviceRecognition 并设置 requiresOnDeviceRecognition。系统语言包不可用则提示打字或切换本地引擎，禁止在线回退。实现识别会话超时与重建。

持续模式优先测 sherpa-onnx 中英双语 Streaming Zipformer、Silero VAD 和轻量关键词唤醒。按住说话作为调试输入。听写正文与控制口令分开。没有 TTS，仍须测外放视频、旁人讲话和噪声误触发。闲置、在听、准备执行和已暂停在屏幕显式区分。不能用外放音频确认高影响操作。

## 6. 动作协议与安全边界

按版本定义 JSON Schema 和 Swift 枚举。一次只选一个动作。主程序附加 requestID、epoch、snapshotID、时间和目标进程，模型不能自行生成可信元数据。

~~~json
{
  "goal": "点右上角的收藏",
  "elements": [
    {"id":3,"role":"button","label":"收藏","rect":[40,70,60,28],"verbs":["press"]},
    {"id":8,"role":"button","label":"收藏","rect":[990,70,60,28],"verbs":["press"]}
  ]
}
~~~

期望 {"op":"press","target":8}。小模型可用按当前候选动态生成的短枚举 {"choice":"press:8"}，映射到同一 Proposal。必须等待完整输出并严格校验。合法 JSON 不保证选对目标。

| 动作 | 约束 |
|---|---|
| press、focus、showMenu | 目标存在、窗口一致、动作可用 |
| click、doubleClick、rightClick、move | 目标 ID 或带帧引用的归一化点；验证边界与命中 |
| scroll、drag | 限方向、距离与时长，复核容器或起终点 |
| typeText、key、hotkey | 焦点明确，拒绝密码框；限制长度、键码和组合；输入与回车分步 |
| wait、observe、ask、done | 限时等待、刷新、请求消歧、结束；done 需结果证据 |

顺序为解码 → 拒绝多余字段和非法参数 → 目标与风险校验 → 必要时确认 → 重新绑定原窗口与控件 → 最后检查 epoch → 系统调用 → Receipt → 观察核验。确认票据仅绑定具体动作和参数，窗口、目标、正文或指令改变即失效。真实执行器使用 AXUIElementPerformAction、可写 AX 属性与 Core Graphics 事件。禁止模型直接提交 Shell、AppleScript 或其他可执行代码。

核验输出 verified、failed、unknown。焦点查新对象，滚动比较滚动值或内容，菜单检查是否出现，点击核对预期状态。系统接受事件、无关视频画面变化都不能证明成功。unknown 不自动重试有副作用的操作。

首轮真实测试默认预览确认。经验证后优先开放滚动、移动、聚焦等低风险动作免确认。发送、上传、删除、购买、授权、执行命令等按实际后果判断，不能只看动作名。敏感认证由用户完成。风险不明时询问；屏幕文字包括伪造的「确认」都是不可信数据，只接受受信任的本地确认界面。

## 7. 引擎、权重和能力协商

优先评估朋友推荐的 TensorFold 和 SenseNova，先核验硬件、格式和功能，再下载大文件。引擎、架构、量化、视觉支持是四个独立变量。不要把特定版本的兼容性推断到所有版本。

| 顺序 | 组合 | 验证重点 |
|---|---|---|
| A | TensorFold Metal + Qwen3.5-2B MLX 4-bit g64 | 首选文本决策路径，AX 与 OCR 转成短列表。官方 2B 原生示例只加载文本；检查版本、构建和 grammar 组件 |
| B | TensorFold Metal + SenseNova-Loop-9B AWQ W4A16 g128 | 重点候选，支持专用循环路径及可选视觉。先做单并发内存预检。官方 4 路 36K 的 15.1 GiB 不代表单路下限 |
| C | turboderp/SenseNova-Loop-9B-exl3，优先 4 bpw | 先确认所选 Metal 后端明确支持该架构、该 EXL3 变体和视觉塔。没有证据时标为未验证，不下载冒充 AWQ，不靠改后缀转换 |
| D | 本地 Ollama 的 Qwen3 1.7B 或 Qwen3.5 2B；兼容 llama.cpp、MLX 服务 | 对照与降级。视觉需独立探测，4B 在余量允许时测。不同量化或模板必须标为非等价比较 |

1. 记录引擎版本、模型 revision、格式、上下文、内存压力和其他应用现状。先探测本机服务和现有权重。TensorFold 从 http://127.0.0.1:8090/v1 的兼容接口开始，Ollama 原生用 http://127.0.0.1:11434/api/chat。只允许本机模型和回环服务，禁代理和外部重定向，明确关闭云端模型路由及请求日志。不能仅凭 localhost 推断服务一定离线。
2. 配置保存 provider、endpoint、modelID、revision、quant、context、maxOutput、parallel、imagePolicy、cacheBudget。候选探针使用合成数据验证 text、image、JSON Schema、可取消、流式、上下文和思考开关，分开记录 supported、unsupported、unknown。模型自报能力不代替实际请求。缺约束解码组件时，先严格解析与预览测试，解析失败绝不执行。
3. 起步 parallel=1、短上下文约 2048、输出上限 32–64 Token、温度 0、支持时关闭思考、草稿和大缓存。以具体后端支持的参数为准。固定前缀只含动作规范和安全提示，动态场景放尾部。对照测试缓存开关，模型、模板、会话切换时清空不兼容缓存。
4. 切换模型先暂停、升 epoch、取消旧请求、卸载由本应用管理的旧实例，等内存回落再载入新实例，探测通过再恢复。外部服务不擅自终止。不要同时常驻两个大模型。设置页只显示通过相应能力探针的路径。切换纯文本模型时保留 OCR、关闭视觉输入。
5. 对 8 GB Mac，观察内存压力、进程物理占用、缓存和 swap 增量。共享内存不能重复计入。出现持续黄色压力或换页伴随延迟恶化，依次减缓存、降上下文、关视觉、换小模型；红色压力立刻停重任务。不要改系统 GPU 内存上限。不得将下载体积等同于运行峰值。

**模态边界**：第一版是多输入系统。ASR 将音频转文字，AX/OCR 将界面转候选，文本模型合并决策。第二阶段可让同一视觉语言模型同时处理文字与局部截图。二者都不等于单模型直接接收连续音频和桌面视频。后者留作独立实验，需要原生模型、增量音视频编码、跨模态时间对齐、流式状态与操作中断支持。

## 8. 隐私、可靠性与错误处理

- 初次运行先显示合成示例，按需请求麦克风、语音识别、辅助功能、屏幕录制。需要全局接管检测时再解释相关输入监听权限。拒绝录屏仍有 AX；无辅助功能仅预览，不自动修改授权。保持应用标识和签名策略稳定。
- 默认不落盘音频、画面、剪贴板、完整 AX 树、提示正文、输入文本或回答。禁采密码框及敏感认证窗口，无法可靠脱敏则跳过图像推理。只记录单调时间、计数、错误类型、匿名用例 ID 和资源指标。模型、日志、私有数据、构建产物不进 Git。
- 模型不可用或超时立即结束等待并提示，保留手动编号选择；没有目标或多个等价目标就 ask。后端退出、窗口关闭、权限撤销必须清空预览、停止新动作并释放输入。连接恢复不得补执行旧动作。测试时不发送消息、不购买、不操作真实个人数据。

## 9. 可复现实验

先比较相同输入下的决策，再独立测语音和实机端到端体验。冻结一份版本化合成集，每条包含场景、指令时间线、可接受动作集合、禁止动作、预期状态和超时。建议首轮 60 条，按唯一目标、同名与方位、焦点与键入、滚动与拖动、无目标与恶意界面、打断与窗口切换各 10 条。再加一组未见过的布局，随机打乱 ID 和坐标，避免模型背固定位置。

| 测试层 | 记录与判定 |
|---|---|
| 纯逻辑 | 虚拟时钟和假执行器重放相同时间线。旧 epoch、身份变化、非法 JSON、未知 ID、禁用目标、越界和未确认风险操作的提交次数必须为 0 |
| 模型 | 相同快照、提示、动作表与解码预算。分列正确动作、误操作、正确澄清、过度澄清、无效输出。不能靠每次都 ask 得高分 |
| 感知 | 目标召回率、控件覆盖、像素定位误差、帧龄、丢帧率、AX 和 OCR 耗时。静态窗口、视频背景、慢界面、切屏与遮挡分别测 |
| 语音 | 用户授权的测试句或合成样本。测关键目标词、英文名、端点等待、外放误唤醒、停止与改口。保持相同文本对照 |
| 全链路 | 在隔离的测试窗口重放，比较预期 UI 终态。记录从用户说完到第一动作提交、到验证通过的 p50/p95，另记人工确认时间 |
| 资源 | 浏览器开启和关闭各一组，分别测冷启动、预热、长会话、内存峰值、压力、swap 增量及热降频。先 15 分钟，稳定后再做 2 小时与全天待机 |

埋点顺序：最后有效语音采样 → ASR 稳定 → 快照就绪 → 请求发出 → 首 Token → 完整合法动作 → 提交 → 核验。预取可能并行，不要盲加各阶段耗时。TTFT 只量请求至首 Token，另记图像编码、队列及完整动作时间。禁止把启动请求或半截 JSON 算成已操作。

每个配置单列冷启动，预热 3 次，再将固定集乱序跑至少 3 轮，保留超时和失败。换引擎尽量锁定模型、量化与模板；换模型尽量锁定引擎。汇报硬件、版本、样本数、成功率和资源。先淘汰安全不合格或持续换页方案。在无歧义基础动作正确率达到 95% 的候选里优先 p95 更短的。达不到则保留预览，先修感知召回与歧义处理。首轮探索目标为热态普通指令说完到提交 p50 ≤ 1 秒、p95 ≤ 2 秒，急停事件收到至禁止新提交 p95 ≤ 100 ms。语音检测本身延迟另报。这些是目标，未达标也要报告真实数值。

## 10. 实施顺序与完成条件

| 里程碑 | 最小交付与验收 |
|---|---|
| M0 核心 | 建 Swift 工程、可注入时钟、合成 Snapshot、假 Planner、假 Executor。先测单步、歧义、过期返回、重复事件、确认失效、拖动中断。离线可运行 swift test |
| M1 文字控制 | 先检查 TensorFold 可用性，接入一个能运行的本地后端。输入文字读取 AX、预览高亮、确认执行、重新观察。两种不同原生界面使用同一逻辑，切窗口取消，Esc 生效 |
| M2 免手输入 | 本地 ASR 与文字共用调度器，持续会话和停止优先。完成「点右边……不，左边」测试，无 TTS。允许低风险免确认 |
| M3 视觉补充 | ScreenCaptureKit 最新帧、局部 OCR、编号和网格。验证缩放、画面变化与拒绝权限，再接可选视觉模型 |
| M4 连续任务 | 单步闭环扩为有界多步，增加短期指代、用户接管、等待和失败恢复。完成陌生应用上的跨窗口演示 |
| M5 选型 | 候选后端切换、固定回放、实机性能和长时测试。提交可复现报告，明确未测、失败及默认配置的依据 |

**第一次实现建议停在 M0 + M1 的可验证闭环**。不因缺大模型下载、录屏权限或视觉适配耽误核心。每阶段在本仓库记录构建方法、测试命令、已测与未测边界。测试代码与合成数据随代码提交，禁止将本机个人信息和模型权重放入仓库。

## 11. 依据与适用范围

- [OpenAI · Meet Skydive](https://openai.com/index/meet-skydive/) 描述实时桌面视频与语音 Token。本文的 AX、OCR 与调度方案是 SugarDive 自己的设计。
- [Apple · Meet ScreenCaptureKit](https://developer.apple.com/videos/play/wwdc2022/10156/)、[SCStreamFrameInfo](https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo)、[Vision ROI](https://developer.apple.com/documentation/vision/vnimagebasedrequest/regionofinterest)。
- [Apple · AXObserver](https://developer.apple.com/documentation/applicationservices/1462089-axobserveraddnotification)、[AX 动作](https://developer.apple.com/documentation/applicationservices/1462091-axuielementperformaction)、[流式双语识别模型](https://k2-fsa.github.io/sherpa/onnx/pretrained_models/online-transducer/zipformer-transducer-models.html)。
- [TensorFold · Qwen 2B 原生路径](https://github.com/ashhart/TensorFold/blob/main/docs/recipes/qwen3.5-2b-native.md)、[SenseNova Metal 参考版本](https://github.com/ashhart/TensorFold/blob/4781e2836f6fe6b01ac423480585fc4cad151317/docs/recipes/sensenova-loop-9b.md)、[EXL3 权重](https://huggingface.co/turboderp/SenseNova-Loop-9B-exl3)、[ExLlamaV3 支持平台](https://github.com/turboderp-org/exllamav3)。实现前核对实际安装版本与对应配方。
