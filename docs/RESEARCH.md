# 8 GB 统一内存上的模型和屏幕检索

2026-12-23 · Apple M2 · 这份记录区分仓库历史、本次离线实验和根据一手资料提出的候选方案。模型卡上的成绩没有计入 SugarDive 成功率。

## 先测模型能看到什么

我重新分析了 [b614915 的 181 条指令](https://github.com/AlexW6385/SugarDive/blob/b614915/Tests/requests.json)。17 张手写屏幕每张只有 8 至 46 项。65 条当时的留出题中，35 条标为 target，仅 1 条标为 multi。[旧评分器](https://github.com/AlexW6385/SugarDive/blob/b614915/Sources/App/Requests.swift)只取首个动作或待确认票据，一些题允许澄清或不行动。即使全部答对，也无法证明能自己走到最后一页。

在仓库根目录运行 `Scripts/recall`。脚本需要完整 Git 历史和 Apple Silicon Swift 工具链。它从历史版本提取屏幕构造器和答案命名规则，单独编译 `ac8f8a0` 和工作区的 Core，不启动模型或操作桌面。原 181 题中，107 题至少有一个按原始元素名和重名序号精确匹配的点击、双击或右键答案。每题只计一次，检查其中任一目标是否出现在模型可见的 `Scene.targets` 中。其余 74 题不纳入此指标。

每张屏幕按遍历顺序在原有项前插入等量的按钮、链接，交替排列，名称均为“选项 + 序号”。原始元素、焦点和提问保持不变。每格是 **原版 → 按目标补选**，分母均为 107。

| 插入项 | limit 40 | limit 56 | limit 70 | limit 110 |
|---|---:|---:|---:|---:|
| 0 | 106 → 107 | 107 → 107 | 107 → 107 | 107 → 107 |
| 40 | 38 → 59 | 85 → 98 | 101 → 107 | 107 → 107 |
| 80 | 2 → 28 | 2 → 28 | 38 → 59 | 101 → 107 |

在 80 项干扰、默认 70 项预算下，补选多找回 21 个目标，仍遗漏 48 个。优先调高候选预算对这个压力场景帮助更大，但要额外测首词时间、提示截断和误点率。这里的 limit 是基础配额，补选可以再加最多 12 项，另有焦点和窗口控件，两个版本的 token 数不完全相同。

另按普通单步模式的 70 项配额运行，仅当元素数超过 70 时传入查询词，0、40、80 项干扰分别为 107、106、59 题命中。导航模式若降到 56 项，重干扰下仅覆盖 28 题，低于原版 70 项的 38 题。

该实验直接构造场景，跳过路由、规则、OCR、真实 AX 读取、模型选择和执行，词典为空。例如有一道题的目标是静态文字，模型能看见，导航语法仍禁止直接点击文字。因此它测的是候选召回，无法把遗漏数量换算成用户操作的失败率。人工干扰项故意排列在最前，同义干扰、滚动时懒加载的控件、跨语言意译和相邻关系仍需另外测。普通规则可在更大的 AX 集合中找目标，模型也有描述未列出对象的途径。

## 选模型时先固定问题和输入

[历史记录](EVALUATION.md)中，4 bit 的 Qwen3.5 4B 和 3 bit 的 9B 在同一组 65 条单步请求中均为 57 条正确，P95 分别为 1.0 和 1.5 秒。9B 权重多约 0.9 GB。参数量和量化同时变化，无法从这里推出提高参数量没有价值。2B 得到 29/65，也不足以支持把所有请求转给小模型。规则与 4B 合并的 61/65 包含路由和目标匹配的共同作用，不能把净差额四题当作规则系统的全部贡献。

| 方向 | 证据与决策 |
|---|---|
| [Qwen3.5 4B](https://huggingface.co/Qwen/Qwen3.5-4B) | 模型支持思考开关，也有视觉能力。原版实际请求向 llama.cpp 提交文本和动作语法，未附图像。先用同一权重检验目标保持、检索和停止条件。 |
| [Qwen3 4B Instruct 2507](https://huggingface.co/Qwen/Qwen3-4B-Instruct-2507) | 官方只提供非思考模式，适合作同规模文本对照。记录 [GGUF 量化版本](https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF/tree/a06e946bb6b655725eafa393f4a9745d460374c9) 和模板。使用空思考块时只能解释为统一提示的结果。 |
| [LFM2.5 1.2B Instruct](https://huggingface.co/LiquidAI/LFM2.5-1.2B-Instruct) | 官方支持中文，有[原厂 GGUF](https://huggingface.co/LiquidAI/LFM2.5-1.2B-Instruct-GGUF/tree/main)。可单独测试低内存下的意图分类。常驻第二个模型会抢占统一内存，先与规则基线逐个比较。 |
| [Qwen3 VL 2B](https://huggingface.co/Qwen/Qwen3-VL-2B-Instruct)、[Gemma 4 E2B IT](https://huggingface.co/google/gemma-4-E2B-it) | 前者列出 GUI 操作能力，后者有图像与音频编码器，E 代表有效参数量。先让视觉模型只在 AX 和 OCR 均缺项时，从脱敏的局部截图选候选，再做几何复核。完整权重、视觉投影、图像 token 都要计入资源预算。 |
| [Fara 7B](https://huggingface.co/microsoft/Fara-7B)、[UI-TARS 1.5 7B](https://huggingface.co/ByteDance-Seed/UI-TARS-1.5-7B) | 专门的视觉操作模型值得用于比较截图定位。按 70 亿参数理想 4 bit 打包，仅权重约 3.5 GB，未包含量化元数据和运行开销。先在更大内存机器验证收益。 |
| [Qwen4 35B A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) | 每步激活 3B 不能按 3B 估算存储。只按 35B 理想 4 bit 打包就需 17.5 GB，另有嵌入和 MTP。当前设备不宜拿它与浏览器常驻。 |

## 推理与语音的可比较试验

- **llama.cpp**。原版固定 b13638、单槽、6144 上下文、160 输出 token、温度 0。区分 [cache_prompt 的前缀复用](https://github.com/ggml-org/llama.cpp/blob/b13638/tools/server/README.md) 与跨请求 RAM 缓存。即便关闭后者，也可能命中当前槽。[检查点逻辑](https://github.com/ggml-org/llama.cpp/blob/b13638/tools/server/server-context.cpp)对首个和接近提示末尾的检查点有例外。测试同屏改问法、改标题、整页变化，分别记录 prompt_n、首个非空输出片段到达时间、生成 token 数和整步耗时。非流式响应总耗时无法替代 TTFT。
- **动态预算**。原版直接对动作首 token 施加语法约束，单独开启思考开关无法给自由推理留空间。可在连续失败时另发一次短的只读规划请求，随后只允许受限动作。规划文本不得直接触发输入。对照组享有相同总时间和操作上限，统计恢复的任务数和多付出的延迟。
- **替换后端**。[MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) 提供原生 Swift 集成，[Guided Generation](https://github.com/ml-explore/mlx-swift-lm/blob/main/Libraries/MLXGuidedGeneration/README.md)支持 EBNF 和 JSON Schema。应先验证动态中文候选、转义与取消行为。[Ollama 本地结构化输出](https://docs.ollama.com/capabilities/structured-outputs)支持 JSON Schema，需单列序列化长度差异。[TensorFold](https://github.com/ashhart/TensorFold)支持 Metal，仓库历史仅跑通 2B。重新比较时先校验同一权重、模板和约束能否执行。上述信息不代表本轮测到了这些后端的性能。
- **ASR**。原版使用本机 SFSpeechRecognizer，利用 [contextualStrings](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/contextualstrings) 提示短语。可比较 [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer)、支持中英文和流式的 [Qwen3 ASR 0.6B](https://huggingface.co/Qwen/Qwen3-ASR-0.6B)，以及支持 Core ML 编码器的 [whisper.cpp](https://github.com/ggml-org/whisper.cpp)。用同一批音频记录中文字符错误率、英文实体完整命中率及尾音到最终文本的时延。分别把人工文本和识别结果送进同一流程，记录哪一步首次偏离。本轮独立回放的配置和限制见 [ASR 记录](ASR.md)。离线文件回放无法测出扬声器回声、真实断句或环境误触发。
- **硬件与数据**。8 GB 上建议一次只载入一套推理权重，保留常用应用，用系统内存压力、换入换出增量和交互延迟判断能否长跑。现有 swap 总量可能来自其他应用。若压力持续升高，先释放模型并保留规则路径。升级到 16 GB 或更多的价值主要在于给视觉、ASR 和常用应用留出空间。训练 LoRA 前应先收集经同意、匿名化且有正确结果的失败轨迹，按应用和页面划分验证集。训练无法恢复根本没送给模型的目标。
