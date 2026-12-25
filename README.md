# SugarDive

Operate your Mac by voice, in Chinese, English or both. Speech recognition (X-ASR, one model for both languages) and the language model run on the Mac itself. No account, no API key, no cost per use.

**[中文](#中文)** · [Design](DESIGN.md) · [Decisions](docs/DECISIONS.md) · [Testing](docs/TESTING.md) · [Guide](docs/USAGE.md)

- **Any app.** It reads the controls that macOS lists for accessibility, so there is no list of supported apps.
- **Both languages in one sentence.** 「点一下那个 Share 按钮」 works. One recognizer hears Chinese and English while you speak.
- **Fast.** It reads the window while you talk. Response time depends on how much of the screen can be reused. Even simple desktop commands go through the model.
- **It cannot make up a button.** The model (Qwen3.5 4B) can only choose from what is on the screen at that moment.
- **Fits in 8 GB.** Developed and measured on a MacBook Air with M2 and 8 GB.

It works best for short, clear steps in the front window. Complex web pages, long tasks and look-alike buttons still go wrong, so keep an eye on it.

## Install

You need a Mac with Apple silicon, macOS 14 or later and about 4 GB of free space.

1. Download **[SugarDive.zip](https://github.com/AlexW6385/SugarDive/releases/latest/download/SugarDive.zip)**, open it and move SugarDive to Applications.
2. Open it. The app is not notarized by Apple, so macOS stops it the first time: go to System Settings › Privacy & Security, scroll down and choose **Open Anyway**.
3. It downloads its models once (2.8 GB) and shows the progress. If you quit in between, it goes on from there.
4. Click the microphone and allow Accessibility and Microphone. Input Monitoring (stops when you take over the mouse) and Screen Recording (reads text that has no label) are optional.

To build it yourself, install Apple's command line tools (`xcode-select --install`), clone this repository and run `Scripts/setup`.

## Use

Click the microphone on the card and speak.

| | |
|---|---|
| Click | click Share · 点右边的收藏 · 点第二个播放 |
| Scroll | scroll down · 往下翻半页 · 回到顶部 |
| Apps and sites | open Safari · 打开 Chrome 搜索天气 |
| Write | 在备注里输入你好 |
| In your own words | 那个讲黑洞的视频打开看看 |
| Several steps | 帮我找到帮助中心里的安装指南 |
| No name on it | 显示编号, then say the number |
| Stop | 停止 · 取消 |

When the card asks for confirmation, check the target and say 「确定」 or “confirm”. This includes recognized delete, payment, overwrite and submission controls, and unfamiliar website suggestions. More in the [guide](docs/USAGE.md) (Chinese).

## Privacy

Audio, screen content and transcripts stay on the Mac. Password fields are not read. Sessions append transcripts and window text to `~/Library/Logs/SugarDive/history.log`. Look through it before you share it.

## 中文

[操作速查与能力边界](docs/COMMANDS.md) · [使用和权限](docs/USAGE.md)

用语音操作 Mac，中文、英文、混着说都可以。语音识别（X-ASR，一个模型听两种语言）和语言模型都在本机运行，不用账号，不用 API，不花钱。

- **不挑应用**：读取 macOS 辅助功能列出的控件，没有「支持列表」。
- **中英文混着说**：「点一下那个 Share 按钮」也行，一个模型边说边听两种语言。
- **快**：你说话时它就在读屏幕，模型耗时取决于能复用多少已读内容。「往下翻」这类简单操作也由模型选择工具。
- **不会凭空点击**：模型（Qwen3.5 4B）只能从当前屏幕上真实存在的控件里选。
- **8 GB 内存能跑**：在 M2、8 GB 的 MacBook Air 上开发和测试。

[项目架构与扩展](docs/ARCHITECTURE.md) · [工具说明](docs/COMMANDS.md)

目前适合在前台窗口做目标明确的短操作。复杂网页、长任务和相似按钮仍会出错，请留意结果。

### 安装

需要 Apple 芯片、macOS 14 以上、约 4 GB 空闲空间。

1. 下载 **[SugarDive.zip](https://github.com/AlexW6385/SugarDive/releases/latest/download/SugarDive.zip)**，解压后把 SugarDive 拖进「应用程序」。
2. 打开它。应用没有做苹果公证，第一次会被系统拦下：到「系统设置 › 隐私与安全性」，往下滚动，点**仍要打开**。
3. 它会自动下载一次模型（2.8 GB）并显示进度，中途退出下次会接着下。
4. 点麦克风，按提示允许辅助功能和麦克风。输入监控（你动鼠标时自动停下）和屏幕录制（识别没有名字的文字）可选。

想自己编译：装好苹果命令行工具（`xcode-select --install`），下载仓库后运行 `Scripts/setup`。

点卡片上的麦克风就可以说话。叫不出名字的按钮，说「显示编号」再报数字。识别到删除、付款、覆盖、提交等按钮，或无法核实模型建议的网站首页时，卡片会先询问。看清目标后再说「确定」。完整说明见[使用说明](docs/USAGE.md)。

声音、屏幕内容和转写都留在本机，不读取密码框。会话日志持续追加到 `~/Library/Logs/SugarDive/history.log`，含转写和部分窗口文字，分享前请检查。

用 Debug 构建、运行 `Scripts/trace.command` 或通过 `open SugarDive.app --args --debug` 启动后，点卡片日志按钮打开同目录的 `history.log.html`。时间轴自动更新，最新事件在上方。语音停顿用浅色背景标出，方便从停顿处往上查看后续事件。展开模型输入可查看上下文和完整提示词。浏览器限制自动更新时可直接刷新。`history.log.html.live.html` 只供页面读取最近更新。日志持续保留，包含转写和窗口内容，请注意本机磁盘占用和隐私。

## License

[MIT](LICENSE). The models, llama.cpp and sherpa-onnx are downloaded separately and have their own licenses.
