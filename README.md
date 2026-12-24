# SugarDive

在 Apple Silicon Mac 上用中文语音操作前台应用。识别和推理都在本机进行。基础指令可离线执行，访问网站和搜索当然会把相应请求发给网站。仓库中没有内置账号、云模型或付费 API。

**[阶段总结、实测与后续计划](docs/STATUS.md)**

当前适合在前台窗口做目标明确的短程操作。复杂网页、多轮纠正和相似按钮仍容易出错，请留意执行结果。

[语音、上下文与视觉实验](docs/VOICE-CONTEXT.md) · [导航实验](docs/RESULTS.md) · [架构](DESIGN.md) · [语音](docs/ASR.md) · [技术选型与召回](docs/RESEARCH.md) · [历史数据](docs/EVALUATION.md)

## 直接使用

已打包的机器执行 `open SugarDive.app`。启动时只有一条空白短条。点短条开启监听，边框变色。上层仅显示转写，点它可暂停或恢复监听。下层显示当前操作或回复，执行中点下层可停止任务。拖动可移动，右键可退出。

- 直接说「向下滚半页」「点右边的收藏」。规则明确时无需等模型。
- 对查找、浏览类目标，试试「帮我找到……」。以「任务」或 `task ` 开头可以显式进入导航。一次说一个终点。模型会在每次操作后重新读屏。看到「尚未核实」时先检查页面。
- 执行中说「等一下」可暂停导航，「继续」会重新观察。说「取消」、点下层卡片或手动接管键鼠可以撤销待执行操作。检测手动接管需要输入监控权限。暂停后如要彻底结束，说「取消」。
- 看到确认提示请核对动作、目标和输入内容，再说「确定」或在卡片的右键菜单中选择「确定」。不要在登录、金融交易、终端或重要资料窗口里无人看管地使用。语音确认不鉴别说话人。模型有可能选错，风险词典不能覆盖所有语言和图标。

## 安装与构建

需要 Apple Silicon、macOS 14+、Xcode 命令行工具（Swift 5.9+）和原生 arm64 Python 3.12–3.14。建议使用 Python 3.13。缺少工具时先运行 `xcode-select --install`，并通过 python.org 或 Homebrew 安装 Python。首次联网安装，预留至少 6 GB 空间。已下载仓库的用户在根目录执行 `Scripts/setup` 即可。

```bash
git clone --branch research/goal-loop https://github.com/AlexW6385/SugarDive.git
cd SugarDive
Scripts/setup
```

脚本校验并安装 llama.cpp b13638、Qwen3.5 4B 4-bit 和 SenseVoice Small int8，在独立虚拟环境安装 sherpa-onnx 2.0.4、NumPy 2.5.5，再编译、签名、启动。模型与语音工作进程位于 `~/Library/Application Support/SugarDive/`。仅本机麦克风采集依赖系统音频接口，不请求 Apple 听写权限。请保留所用 Python。若需重装语音组件，运行 `Scripts/sense` 并重新启动应用。模型各自的许可见 [Qwen](https://huggingface.co/Qwen/Qwen3.5-4B) 和 [SenseVoice](https://huggingface.co/FunAudioLLM/SenseVoiceSmall)。

默认沿用已有签名身份，没有时使用临时签名，重编译后可能需重新授权。需要固定身份时可自行运行 `Scripts/signing-setup` 后再打包。该步骤会修改登录钥匙串。系统隐私权限需本人授权。

| 权限 | 用途 |
|---|---|
| 辅助功能 | 读窗口、复核控件、点击和输入 |
| 输入监控 | 检测手动接管 |
| 麦克风 | 本机 SenseVoice 语音转文字 |
| 屏幕录制 | 读屏问答和文字定位时用 OCR 补充窗口文字 |

## 在测试窗口试用

先 `open Lab.app`。按难度尝试以下指令。Lab 的蓝牙是测试开关，不会修改系统设置。

| 级别 | 说法 |
|---|---|
| 1 | 点分享 |
| 2 | 帮我点一下右边那个收藏 |
| 3 | 点收藏。等编号出现，再说「左边的」 |
| 4 | 点分享然后点右边的收藏 |
| 5 | 另开 `open -n Lab.app --args --fixture`，说「帮我找到科普书里的星空图鉴并打开详情」 |
| 6 | 重新打开上述资料库，说「帮我打开旅行指南里的海岛地图」 |

探索日常场景可试「切换到 Safari」「在当前页面搜索框里搜索行星」「回到刚才的页面」「任务 找到帮助中心里的安装指南」。这些依赖当前界面、语言和权限。自主模式目前针对导航，尚不能可靠完成跨应用的开放式事务。

## Say

| | |
|---|---|
| Click | 点分享 · 点右边的收藏 · 点第二个播放 · 双击项目 · 右键项目 · 打开蓝牙 |
| Go on from there | 左边的 · 第二个 · 另一个 · 不，左边的 · 再来一次 |
| Scroll | 往下翻半页 · 往下滚一点 · 回到顶部 · 滚到最下面 |
| Write | 输入你好 · 在备注里输入你好 · 搜索天气 |
| Keys and commands | 复制 · 撤销 · 保存 · 按回车 · 按 command shift t · 声音大一点 · 暂停 · 截图 |
| Apps and windows | 打开微信 · 打开浏览器 · 切换到 Safari · 切回去 · 退出音乐 · 新建标签页 · 最大化窗口 |
| Menus | 点文件菜单里的导出图片 |
| Drag | 把项目拖到目标文件夹 |
| In your own words | 那个讲黑洞的视频打开看看 · 后面还有吗 · 上 YouTube 看看 · 35 除以 7 是几 |
| Several steps | 点分享然后点复制链接 · 打开 Chrome 搜索天气 |
| Things without a name | 显示编号 · 网格 |
| Stop | 取消 · 停止 · 停止听 |

## 复测

在仓库目录运行。将前台测试与后台模型评测分开运行，避免两份模型争用 8 GB 内存。

```bash
Scripts/swift test -j 2
Scripts/recall
Scripts/first-step
Scripts/measure replay
Scripts/asr
Scripts/measure lab
Scripts/measure autonomous
Scripts/summary Runs/某次评测.log Runs/某次采样.csv
```

- `first-step` 和 `recall` 需要仓库历史。前者走真实模型，后者只检查候选集合。回放用合成界面，不访问桌面。
- `asr` 需要已有标注音频，详见 [ASR](docs/ASR.md)。`lab` 和 `autonomous` 需要独占前台，使用独立 Lab 实例。应用内检查会退出其他 SugarDive 实例。
- 原来的 `Scripts/check basic` 和 `Scripts/check smart "玩家名 #标签"` 仍可运行。前者会操作真实应用，后者会访问外部网站。两者按步骤提供指令，不能作为自主任务成绩。敏感动作不再自动确认。建议使用独立测试账户。可选的 `aloud` 会播放并录入声音，不改变系统音量。
- 每次启动默认在 `~/Library/Logs/SugarDive/` 新建本机会话日志，记录中间转写、最终指令、识别时序、模型判断和卡片反馈，不保存原音。可能包含背景谈话、搜索内容和窗口文字，不自动清理，分享前请检查隐私。可用 `--log 路径` 指定文件。
